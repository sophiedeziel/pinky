# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../pinky-core/test/support/plain_ruby"
require_relative "../../pinky-tla/test/support/recorded_java"

# `pnk spec`, run as a person does in a copy of the ferry company's app, on the spec that pnk export tla wrote (RFC 0016, "Checking a
# spec", #180). What it finds in a spec is tested in pinky-tla.
class PnkSpecTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = "#{ROOT}/pinky-cli/exe/pnk"
  LIBRARIES = %w[core cli tla].map { |name| "-I#{ROOT}/pinky-#{name}/lib" }.freeze

  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk spec"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry/.", @folder)
  end

  def teardown = FileUtils.remove_entry(@folder)

  def path(file) = File.join(@folder, file)

  def pnk(*arguments)
    RecordedJava.across do |option, more|
      out, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, **more }, RbConfig.ruby, *LIBRARIES, option, PNK, *arguments, chdir: @folder)
      [out, err, status.exitstatus]
    end
  end

  def exported
    out, err, code = pnk("export", "tla", "Crossings::Sailing")
    assert_equal 0, code, out + err
  end

  def test_it_checks_the_exported_spec_and_saves_the_result
    exported
    out, err, code = pnk("spec")

    assert_equal [0, ""], [code, err]
    assert_match(%r{\Aspec/Crossings\.tla: no rule is broken, and every action ran, within 5 steps\. TLC saw [\d,]+ states\.\n}, out)
    assert_match(%r{^Saved in spec/Crossings\.result\.json\.\nNext: .+\.\n\z}, out)
    saved = JSON.parse(File.read(path("spec/Crossings.result.json")))
    assert_equal [0, "Crossings", %w[Crossings.cfg Crossings.tla]], saved.values_at("exit_code", "spec").push(saved["files"].keys)
    # By its name too.
    assert_equal 0, pnk("spec", "Crossings").last
  end

  def test_a_broken_rule_is_exit_code_1_and_is_saved
    exported
    spec = path("spec/Crossings.tla")
    File.write(spec, File.read(spec).sub(/^  \/\\ full:: .*$/, "  /\\ full:: TRUE"))
    out, err, code = pnk("spec", "Crossings")

    assert_equal [1, ""], [code, err]
    # A part of a flow stores too many before the flow ends: that is found first, where the call is made.
    assert_match(/\Aspec\/Crossings\.tla: a call of \w+ breaks Sailing_1 after its part Board, within 5 steps\. The shortest run to the state where that call is made:\n  1\. Init\n/, out)
    assert_match(/\nNext: change \w+ so that it refuses that call, or change Sailing_1\. Then run pnk spec again\.\n\z/, out)
    assert_equal [1, ["Sailing_1"]], JSON.parse(File.read(path("spec/Crossings.result.json"))).values_at("exit_code", "broken")
  end

  # No answer saves nothing, so a result that was saved before is still about the files that it names.
  def test_no_answer_is_exit_code_2_and_saves_nothing
    exported
    config = path("spec/Crossings.cfg")
    File.write(config, "#{File.read(config)}VIEW sailing\n")
    out, err, code = pnk("spec")

    assert_equal [2, ""], [code, out]
    assert_match(%r{\Aspec/Crossings\.cfg:\d+: VIEW sailing would change what TLC checks.*\nNext: take it out of spec/Crossings\.cfg\.\n\z}, err)
    refute_path_exists path("spec/Crossings.result.json")
  end

  # A filter beside the two lists in Next could hide a call that never runs, so it is no answer. Its twin is the spec as exported.
  def test_a_filter_in_next_is_exit_code_2
    exported
    spec = path("spec/Crossings.tla")
    text = File.read(spec)
    File.write(spec, text.sub("Next == Operations \\/ Environment", "Next == (Operations \\/ Environment) /\\ sailing = <<>>").tap { |filtered| refute_equal text, filtered })
    out, err, code = pnk("spec")

    assert_equal [2, ""], [code, out]
    assert_match(%r{\A.*\n  spec/Crossings\.tla:\d+: Next has to be Operations \\/ Environment, and nothing else}m, err)
    assert_match(/\nNext: .+\.\n\z/, err)
    refute_path_exists path("spec/Crossings.result.json")
  end

  def test_what_it_refuses_before_any_check
    { %w[spec Nowhere] => %r{\AThere is no spec/Nowhere\.tla, so the module Nowhere has no spec\.\nNext: .+\.\n\z},
      %w[spec] => %r{\AThere is no spec in spec/\.\nNext: .+\.\n\z},
      %w[spec Crossings Passes] => /\Apnk spec takes the name of one module at most, and --fetch-java\.\nNext: write pnk spec/,
      %w[spec --all] => /\Apnk spec takes the name of one module at most/ }.each do |arguments, words|
      out, err, code = pnk(*arguments)

      assert_equal [2, ""], [code, out], arguments.join(" ")
      assert_match(words, err)
    end
  end

  # RFC 0030 (#445): a pass has 3 rides, and a return trip uses 2, so it stops at 1 ride. The details are in pinky-tla's FairnessTest.
  FARES = <<~'TLA'
    ---- MODULE Fares ----
    EXTENDS Integers, TLC
    CONSTANTS PassIds, PassIds_elsewhere
    ASSUME PassIds \cap PassIds_elsewhere = {}
    VARIABLES pass
    vars == <<pass>>
    PassIds_given == DOMAIN pass \cup PassIds_elsewhere
    Init == pass = <<>>
    Issue(id) == pass' = pass @@ (id :> [rides_left |-> 3])
    UseReturn(id) ==
      /\ not_found:: id \in DOMAIN pass
      /\ too_few:: pass[id].rides_left >= 2
      /\ pass' = [pass EXCEPT ![id].rides_left = @ - 2]
    Operations ==
      \/ \E id \in PassIds \ DOMAIN pass : Issue(id)
      \/ \E id \in PassIds_given : UseReturn(id)
    Environment == FALSE
    Next == Operations \/ Environment
    Spec == Init /\ [][Next]_vars /\ WF_vars(Next) FAIR
    All_at(n) == \A id \in PassIds : id \in DOMAIN pass /\ pass[id].rides_left = n
    Ends == RULE
    ====
  TLA
  ONE = "id \\in DOMAIN pass /\\ pass[id].rides_left > 0 /\\ pass' = [pass EXCEPT ![id].rides_left = @ - 1]"

  def fares(rule, fair: "")
    FileUtils.mkdir_p(path("spec"))
    File.write(path("spec/Fares.tla"), FARES.sub("FAIR", fair).sub("RULE", rule))
    File.write(path("spec/Fares.cfg"), "SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\nPROPERTIES\n  Ends\nCONSTANTS\n  PassIds = {p1, p2}\n  PassIds_elsewhere = {p0}\n")
    pnk("spec", "Fares")
  end

  # On main, TLC found no error, and pnk spec said "no rule is broken". With /\ Next, the step can never happen, and TLC finds the pass
  # that stops at 1 ride.
  def test_fairness_on_a_step_that_next_doesnt_have_is_exit_code_2
    one = "/\\ \\A id \\in PassIds : WF_vars(#{ONE})"
    out, err, code = fares("<>All_at(0)", fair: one)
    assert_equal [2, ""], [code, out]
    assert_match(/\AFares\.tla:19: the fairness is about a step that Next may not have, so a false "eventually" could hold\.\nNext: write the step with \/\\ Next/, err)
    refute_path_exists path("spec/Fares.result.json")

    out, err, code = fares("<>All_at(0)", fair: one.sub("@ - 1])", "@ - 1] /\\ Next)"))
    assert_equal [1, ""], [code, err]
    assert_match(/\Aspec\/Fares\.tla: Ends is broken, with every state: this run never gets there\.\n.*p1 :> \[rides_left \|-> 1\] @@ p2 :> \[rides_left \|-> 1\]\)\n  \d\. Nothing changes from here on\.\n/m, out)
  end

  # TLC reads P ~> Q, []<>P and <>[]P as pnk spec gives them, and finds a false one broken.
  def test_the_forms_of_a_rule_about_a_run_go_to_tlc
    rule = "(\\A id \\in PassIds : (id \\in DOMAIN pass) ~> (id \\in DOMAIN pass /\\ pass[id].rides_left = 1)) /\\ []<>All_at(1) /\\ <>[]All_at(1)"
    out, err, code = fares(rule)
    assert_equal [0, ""], [code, err], out
    assert_match(%r{\Aspec/Fares\.tla: no rule is broken, and every action ran\. TLC saw \d+ states\.\nEnds holds, under WF_vars\(Next\)\. Pinky hasn't checked that fairness against the app\.\n}, out)
    assert_equal({ "Ends" => ["WF_vars(Next)"] }, JSON.parse(File.read(path("spec/Fares.result.json")))["fairness"])

    out, err, code = fares("[]<>All_at(0)")
    assert_equal [1, ""], [code, err]
    assert_match(%r{\Aspec/Fares\.tla: Ends is broken, with every state: this run never gets there\.\n}, out)
  end

  # A pass never has 0 rides, so this P ~> Q holds in TLC and checks nothing. Its twin is the P ~> Q above, whose P is reached.
  def test_a_p_that_no_run_reaches_is_exit_code_1
    out, err, code = fares("\\A id \\in PassIds : (id \\in DOMAIN pass /\\ pass[id].rides_left = 0) ~> All_at(0)")

    assert_equal [1, ""], [code, err]
    assert_match(%r{\Aspec/Fares\.tla:21: Ends checked nothing: no run of the design reaches id \\in DOMAIN pass /\\ pass\[id\]\.rides_left = 0\.\n}, out)
    assert_match(/\nNext: make sure an action can reach it, or give spec\/Fares\.cfg values that do\. If it can never happen, remove the rule\.\n\z/, out)
    assert_equal [1, ["Ends"]], JSON.parse(File.read(path("spec/Fares.result.json"))).values_at("exit_code", "checked_nothing")
  end
end
