# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../pinky-core/test/support/plain_ruby"
require_relative "../../pinky-tla/test/support/recorded_java"

# `pnk spec` on fairness and on rules about a run (RFC 0030, #445), run as a person does in a copy of the ferry company's app. A pass has
# 3 rides and a return trip uses 2, so a pass stops at 1 ride. Fairness on a step that Next doesn't have, or a rule that assumes
# something of the run, made "every pass is used up" hold. Each form that is refused has a twin that TLC checks.
class PnkSpecFairnessTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = "#{ROOT}/pinky-cli/exe/pnk"
  LIBRARIES = %w[core cli tla].map { |name| "-I#{ROOT}/pinky-#{name}/lib" }.freeze

  FARES = <<~'TLA'
    ---- MODULE Fares ----
    EXTENDS Integers, TLC
    CONSTANTS PassIds, PassIds_elsewhere
    ASSUME PassIds \cap PassIds_elsewhere = {}
    VARIABLES pass
    INSTANCE_LINE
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

    MORE
    Spec == Init /\ [][Next]_vars /\ FAIR

    \* Some pass has n rides left; every pass is made, and has n left.
    Some_at(n) == \E id \in DOMAIN pass : pass[id].rides_left = n
    All_at(n) == \A id \in PassIds : id \in DOMAIN pass /\ pass[id].rides_left = n
    AFTER
    RULES
    ====
  TLA
  # The step of one ride, which the app doesn't have.
  ONE = "id \\in DOMAIN pass /\\ pass[id].rides_left > 0 /\\ pass' = [pass EXCEPT ![id].rides_left = @ - 1]"
  FAIR = "WF_vars(Next)"
  # True under FAIR: each pass is made, and used once.
  TRUE_RULE = "<>All_at(1)"

  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk spec"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry/.", @folder)
  end

  def teardown = FileUtils.remove_entry(@folder)

  def path(file) = File.join(@folder, file)

  # spec/Fares.tla with this fairness, these rules by name, `more` before Spec and `after` before the rules. `requirements` is the body of FaresRequirements.tla,
  # which Fares uses as Req.
  def fares(fair: FAIR, rules: { "Ends" => TRUE_RULE }, more: "", after: "", requirements: nil)
    FileUtils.mkdir_p(path("spec"))
    instance = requirements ? "Req == INSTANCE FaresRequirements" : ""
    File.write(path("spec/FaresRequirements.tla"), "---- MODULE FaresRequirements ----\nEXTENDS Integers\nVARIABLES pass\n#{requirements}\n====\n") if requirements
    text = FARES.sub("INSTANCE_LINE", instance).sub("MORE", more).sub("AFTER", after).sub("FAIR", fair).sub("RULES", rules.map { |name, body| "#{name} == #{body}" }.join("\n"))
    File.write(path("spec/Fares.tla"), text)
    File.write(path("spec/Fares.cfg"), "SPECIFICATION Spec\nCHECK_DEADLOCK FALSE\nPROPERTIES\n#{rules.keys.map { |name| "  #{name}\n" }.join}" \
                                       "CONSTANTS\n  PassIds = {p1, p2}\n  PassIds_elsewhere = {p0}\n")
  end

  def pnk(**)
    fares(**)
    RecordedJava.across do |option, more|
      out, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, **more }, RbConfig.ruby, *LIBRARIES, option, PNK, "spec", "Fares", chdir: @folder)
      [out, err, status.exitstatus]
    end
  end

  def line(text) = File.read(path("spec/Fares.tla")).lines.index { |one| one.include?(text) } + 1

  def assert_refused(words, **)
    out, err, code = pnk(**)

    assert_equal [2, ""], [code, out], err
    assert_match(words, err)
    assert_match(/\nNext: .+\.\n\z/, err)
    refute_path_exists path("spec/Fares.result.json")
  end

  def assert_checked(code, words = nil, **)
    out, err, exit_code = pnk(**)

    assert_equal [code, ""], [exit_code, err], out
    assert_match(words, out) if words
  end

  FAIRNESS = /\AFares\.tla:(\d+): the fairness is about a step that Next may not have, so a false "eventually" could hold\.\nNext: write the step with \/\\ Next, as in WF_vars\(… \/\\ Next\), or use Next, Operations or Environment alone\.\n\z/
  ASSUMES = "assumes something of the run, so it could hold with nothing checked.\nNext: write it as claims, such as <>(…) or P ~> Q, with only /\\ and \\A around them. " \
            "Fairness in Spec is assumed by every rule: add only the weakest one the app gives, on the one step it needs.\n"

  # The RFC's Motivation. TLC finds no error with the step of one ride, and pnk spec on main said "no rule is broken". With /\ Next, the step
  # can never happen, and TLC finds the pass that stops at 1 ride.
  def test_fairness_on_a_step_that_next_doesnt_have_is_exit_code_2
    one = "#{FAIR} /\\ \\A id \\in PassIds : WF_vars(#{ONE})"
    assert_refused(FAIRNESS, fair: one, rules: { "UsedUp" => "<>All_at(0)" })
    assert_equal line("WF_vars(id"), Integer(pnk(fair: one, rules: { "UsedUp" => "<>All_at(0)" })[1][FAIRNESS, 1])

    assert_checked(1, /\Aspec\/Fares\.tla: UsedUp is broken, with every state: this run never gets there\.\n.*rides_left \|-> 1\] @@ p2 :> \[rides_left \|-> 1\]\)\n  \d\. Nothing changes from here on\.\n/m,
                   fair: one.sub("@ - 1])", "@ - 1] /\\ Next)"), rules: { "UsedUp" => "<>All_at(0)" })
  end

  # Each is a step that Next may not have, or a name that isn't this spec's Next. FaresRequirements can't name Fares's Next, so its Next
  # is another one, and a Next in a LET is too.
  def test_fairness_in_any_other_form_is_exit_code_2
    {
      "\\/ on the way" => { fair: "\\A id \\in PassIds : WF_vars((#{ONE}) \\/ (UseReturn(id) /\\ Next))" },
      "\\E on the way" => { fair: "WF_vars(\\E id \\in PassIds : UseReturn(id) /\\ Next)" },
      "IF on the way" => { fair: "\\A id \\in PassIds : WF_vars(IF id = id THEN UseReturn(id) /\\ Next ELSE FALSE)" },
      "a parameter for Next" => { fair: "\\A id \\in PassIds : WF_vars(Fair(id, Next))", more: "Fair(id, N) == UseReturn(id) /\\ N\n" },
      "a branch by name" => { fair: "\\A id \\in PassIds : WF_vars(UseReturn(id))" },
      "a branch by name, in SF" => { fair: "\\A id \\in PassIds : SF_vars(UseReturn(id))" },
      "a branch by name, through a definition" => { fair: "Fair", more: "Fair == \\A id \\in PassIds : WF_vars(UseReturn(id))\n" },
      "another module's Next" => { fair: "WF_vars(Req!Next)", requirements: "Next == pass' = pass" }
    }.each do |name, given|
      out, err, code = pnk(**given)
      assert_equal [2, ""], [code, out], name
      assert_match(FAIRNESS, err, name)
    end
    # Fares uses FaresRequirements without a name here, so that its Fair_let is Fares's too.
    fares(fair: "WF_vars(Fair_step)", requirements: "Fair_step == LET Next == pass' = pass IN Next")
    File.write(path("spec/Fares.tla"), File.read(path("spec/Fares.tla")).sub("Req == INSTANCE FaresRequirements", "INSTANCE FaresRequirements"))
    _, err, code = RecordedJava.across { |option, more| Open3.capture3({ **PlainRuby::ENVIRONMENT, **more }, RbConfig.ruby, *LIBRARIES, option, PNK, "spec", "Fares", chdir: @folder) }
    assert_equal 2, code.exitstatus
    assert_match(FAIRNESS, err)
  end

  # Fairness that Spec doesn't use assumes something that nothing says.
  def test_fairness_outside_spec_is_exit_code_2
    assert_refused(/\AFares\.tla:\d+: Unused has fairness outside Spec, and fairness stands in Spec only\.\n/, more: "Unused == \\A id \\in PassIds : WF_vars(UseReturn(id) /\\ Next)\n")
  end

  # The twins: Next by its name, or joined to a step with /\, directly or through a definition.
  def test_fairness_about_a_step_of_next_is_checked
    [
      { fair: FAIR },
      { fair: "#{FAIR} /\\ \\A id \\in PassIds : WF_vars(UseReturn(id) /\\ Operations)" },
      { fair: "#{FAIR} /\\ \\A id \\in PassIds : Fair(id)", more: "Fair(id) == WF_vars(UseReturn(id) /\\ Next)\n" },
      { fair: "#{FAIR} /\\ \\A id \\in PassIds : SF_pass(Step(id))", more: "Step(id) == UseReturn(id) /\\ Next\n" },
      { fair: "#{FAIR} /\\ WF_vars(Environment)" }
    ].each { |given| assert_checked(0, /\Aspec\/Fares\.tla: no rule is broken, and every action ran\. TLC saw \d+ states\.\n/, **given) }
  end

  # A rule that assumes something of the run: each passed in TLC, and is refused. Some forms SANY or the reader refuse already.
  def test_a_rule_that_assumes_something_is_exit_code_2
    {
      "(\\A id \\in PassIds : WF_vars(#{ONE})) => <>All_at(0)" => "",
      "~<>Some_at(1) => <>All_at(0)" => "",
      "(~<>[][FALSE]_vars) => <>All_at(0)" => "",
      "<>All_at(0) \\/ <>All_at(1)" => "",
      "All_at(3) => <>All_at(0)" => "",
      "\\E id \\in PassIds : <>(id \\in DOMAIN pass /\\ pass[id].rides_left = 0)" => "",
      "~<>Some_at(3)" => "",
      "IF Some_at(3) THEN <>All_at(0) ELSE TRUE" => "",
      "<>[]<>All_at(1)" => "",
      "<>[][pass' = pass]_vars" => "",
      "Wrap(~<>Some_at(1) => <>All_at(0))" => "Wrap(F) == F\n",
      "Part(1) /\\ <>All_at(1)" => "Part(n) == ~<>Some_at(n) => <>All_at(0)\n",
      "LET Live == ~<>Some_at(1) => <>All_at(0) IN Live" => "",
      "Req!If_so(~<>Some_at(1), <>All_at(0))" => nil
    }.each do |rule, more|
      requirements = "If_so(p, q) == p => q" if more.nil?
      out, err, code = pnk(rules: { "UsedUp" => rule }, after: more.to_s, requirements:)
      assert_equal [2, ""], [code, out], rule
      assert_equal "Fares.tla:#{line("UsedUp ==")}: UsedUp #{ASSUMES}", err, rule
    end
    { "[]<>(ENABLED Next)" => /Pinky doesn't read this part of TLA\+:\n  spec\/Fares\.tla:\d+: ENABLED\n/, "<>(pass' = pass)" => /\ASANY can't read spec\/Fares\.tla:\n.*<> followed by action/m }.each do |rule, words|
      assert_refused(words, rules: { "UsedUp" => rule })
    end
  end

  # The twins: claims, with /\ and \A around them, directly, through a definition, a LET or an INSTANCE. TLC checks each.
  def test_a_rule_made_of_claims_is_checked
    {
      "<>All_at(1) /\\ \\A id \\in PassIds : <>(id \\in DOMAIN pass)" => "",
      "[][\\A id \\in DOMAIN pass : pass'[id].rides_left <= pass[id].rides_left]_pass" => "",
      "\\A id \\in PassIds : (id \\in DOMAIN pass) ~> (id \\in DOMAIN pass /\\ pass[id].rides_left = 1)" => "",
      "[]<>All_at(1)" => "",
      "<>[]All_at(1)" => "",
      "Wrap(<>All_at(1))" => "Wrap(F) == F\n",
      "LET Live == <>All_at(1) IN Live /\\ []<>All_at(1)" => "",
      "Req!Both(<>[]All_at(1), Some_at(3) ~> Some_at(1))" => nil
    }.each do |rule, more|
      requirements = "Both(p, q) == p /\\ q" if more.nil?
      assert_checked(0, /\Aspec\/Fares\.tla: no rule is broken, and every action ran\. TLC saw \d+ states\.\n/, rules: { "Ends" => rule }, after: more.to_s, requirements:)
    end
  end

  # TLC reads the new forms, and finds each false one broken.
  def test_a_false_claim_is_broken
    ["[]<>All_at(0)", "<>[]All_at(0)", "\\A id \\in PassIds : (id \\in DOMAIN pass) ~> (id \\in DOMAIN pass /\\ pass[id].rides_left = 0)"].each do |rule|
      assert_checked(1, /\Aspec\/Fares\.tla: Ends is broken, with every state: this run never gets there\.\n/, rules: { "Ends" => rule })
    end
  end
end
