# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky-cli"

# `--json` (#29; RFC 0008, "The command line"; RFC 0012): one document on standard output and nothing else, for a program.
class JsonTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "#{ROOT}/pinky-cli/exe/pnk"].freeze
  Document = Pinky::Internal::CLI::Document
  MODULE = "app/passes.rb"
  AGGREGATE = "app/passes/aggregates/pass.rb"
  USE = "app/passes/operations/use_rides.rb"
  GUARD = "input.rides <= pass.rides_left"

  # The app that `pnk new` creates.
  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk-json"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/template/.", @folder)
  end

  def teardown = FileUtils.remove_entry(@folder)

  def pnk(*arguments)
    out, err, status = Open3.capture3({ "HOME" => @folder }, *PNK, *arguments, chdir: @folder)
    [out, err, status.exitstatus]
  end

  # The document of a command. It is all of standard output, and holds the exit code.
  def document(expected, *arguments)
    out, err, code = pnk(*arguments)
    assert_equal expected, code, out + err
    assert_equal 1, out.lines.size, out
    found = JSON.parse(out)
    assert_equal [1, arguments.find { |one| !one.start_with?("-") }, code], found.values_at("format", "command", "exit_code")
    assert_empty texts(found).grep(/Next: |#{Regexp.escape(@folder)}/), "a next step or a path from this machine is in a text"
    @said = err
    found
  end

  def texts(value)
    case value
    when Hash then value.values.flat_map { |held| texts(held) }
    when Array then value.flat_map { |held| texts(held) }
    else [*(value if value.is_a?(String))]
    end
  end

  def change(file, from, to)
    text = File.read("#{@folder}/#{file}")
    assert_includes text, from
    File.write("#{@folder}/#{file}", text.sub(from) { to })
  end

  def test_a_check_that_passes
    found = document(0, "check", "--json")
    search = found["searches"].fetch(0)

    assert_equal [nil, nil, []], found.values_at("error", "next", "problems")
    assert_equal [["Passes"], [], true, 5, [], nil], search.values_at("modules", "linked", "exhausted", "steps_covered", "in_part", "next")
    assert_equal({ "steps" => 5, "per_kind" => 2, "states" => 200_000, "inputs" => 10_000, "values" => "field_limits_and_samples" }, search["bounds"])
    rule = search["rules"].fetch(0)
    assert_equal ["Passes::Pass", "invariant", "proved", true, []], rule.values_at("on", "kind", "level", "passes", "notes")
    # What is empty is there.
    assert_equal [[], []], search.values_at("vacuous", "unconfirmed")
    assert_equal({ "created" => ["contracts/passes.json"], "updated" => [], "removed" => [] }, found["this_run"]["files"]["contracts"])
    assert_empty @said
  end

  # The time it took and what was on disk are under one key.
  def test_two_runs_differ_in_one_key_only
    one, two = Array.new(2) { document(0, "check", "--json").tap { |found| refute_empty found.delete("this_run").fetch("seconds") } }

    assert_equal one, two
  end

  def test_a_problem_has_its_rule_its_run_and_its_next_step
    change(USE, GUARD, "#{GUARD} + 1")
    found = document(1, "check", "Passes", "--json")
    problem = found["problems"].fetch(0)

    assert_equal ["violation", ["Passes"], [{ "on" => "Passes::Pass", "sentence" => "a pass never has fewer than zero rides left" }]], problem.values_at("kind", "modules", "rules")
    assert_equal 'the guard "the pass has enough rides" let this call through: tighten it.', problem["next"]
    assert_equal problem["next"], found["next"]
    assert_equal ["1. Passes.issue(rides: 1) # creates pass_1", "2. Passes.use_rides(pass_id: pass_1, rides: 2)"], problem["run"]["text"]
    assert_equal [{ "call" => "Passes.issue", "input" => { "rides" => 1 }, "creates" => ["pass_1"] },
                  { "call" => "Passes.use_rides", "input" => { "pass_id" => { "id" => "pass_1" }, "rides" => 2 }, "creates" => [] }], problem["run"]["calls"]
    # A run breaks it, whatever its level is.
    refute found["searches"][0]["rules"][0]["passes"]
    assert_equal [nil, nil], found["this_run"]["files"].values_at("signatures", "contracts")
  end

  # Passes is searched with 1 step, which reaches no broken rule, and the search of Crossings, linked to it, breaks one.
  def test_a_rule_that_another_search_breaks_does_not_pass
    FileUtils.rm_r(Dir.glob("#{@folder}/*"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry/.", @folder)
    change(AGGREGATE, "refusal: :not_enough_rides", "refusal: :not_enough_rides, accept: :runtime, because: \"a test\"")
    change(USE, GUARD, "#{GUARD} + 1")
    File.write("#{@folder}/pinky.yml", "search:\n  modules:\n    Passes:\n      steps: 1\n")
    found = document(1, "check", "--json")
    passes = found["searches"].find { |search| search["modules"] == ["Passes"] }

    assert_equal 1, passes["bounds"]["steps"]
    assert_equal [["runtime", "runtime", false]], passes["rules"].map { |rule| rule.values_at("level", "accept", "passes") }
    assert_includes found["problems"].flat_map { |problem| problem["rules"] }.map { |rule| rule["on"] }, "Passes::Pass"
  end

  # RFC 0012: a search that stopped, or that left inputs out (RFC 0023), isn't exhausted.
  def test_a_search_that_did_not_finish_is_not_exhausted
    File.write("#{@folder}/pinky.yml", "search:\n  states: 3\n")
    stopped = document(0, "check", "--json")["searches"].fetch(0)
    assert_equal [false, 3], stopped.values_at("exhausted", "states")
    assert_operator stopped["steps_covered"], :<, 5
    assert_match(/raise states: in pinky\.yml/, stopped["next"])
    assert_equal %w[never_seen], stopped["vacuous"].map { |one| one["evidence"] }.uniq
    stopped["vacuous"].each { |one| refute_nil one["next"] }

    File.write("#{@folder}/pinky.yml", "search:\n  inputs: 1\n")
    found = document(0, "check", "--json")
    part = found["searches"].fetch(0)
    assert_equal [false, 5], part.values_at("exhausted", "steps_covered")
    refute_empty part["in_part"]
    # Its contract says so too.
    assert_equal ["contracts/passes.json"], found["this_run"]["files"]["contracts"]["updated"]
  end

  # Without an answer, every rule reads as checked at runtime only, and that isn't what is known of it (#229).
  def test_a_check_without_an_answer_gives_no_level
    File.write("#{@folder}/late.rb", "LATE = 1\n")
    change(USE, GUARD, "(require File.join(#{@folder.dump}, \"late.rb\")) || #{GUARD}")
    ["check", "explain"].each do |command|
      found = document(2, command, "--json")
      assert_match(/late\.rb/, found["error"])
      assert_match(/\Arequire late\.rb/, found["next"])
      rules = (found["searches"] || found["modules"]).fetch(0)["rules"]
      assert_equal [[nil, nil]], rules.map { |rule| rule.values_at("level", "passes") }
    end
  end

  def test_an_explanation
    found = document(0, "explain", "--json")
    mod = found["modules"].fetch(0)
    use = mod["calls"].find { |call| call["name"] == "use_rides" }

    assert_equal [0, nil, "Passes", []], [found["problems"], found["next"], mod["module"], mod["machines"]]
    assert_equal ["operation", "everyone", "changes", "Passes::Pass", []], use.values_at("kind", "to", "verb", "aggregate", "parts")
    assert_equal({ "name" => "rides", "type" => "Integer", "of" => nil, "min" => 1, "max" => nil }, use["inputs"].last)
    assert_equal [["invalid_input", [], nil], ["not_found", ["the pass exists"], nil], ["not_enough_rides", ["the pass has enough rides"], "Buy more rides."]],
                 use["refusals"].map { |one| one.values_at("code", "unless", "next") }
    assert_equal "proved", mod["rules"][0]["level"]
    refute found.key?("this_run")
  end

  # The facts that the text says, of flows, machines and listings.
  def test_an_explanation_of_flows
    FileUtils.rm_r(Dir.glob("#{@folder}/*"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry/.", @folder)
    found = document(0, "explain", "Crossings", "--json")
    assert_equal [2, "run pnk check Crossings, which says what to correct."], found.values_at("problems", "next")
    calls = found["modules"].fetch(0)["calls"].to_h { |call| [call["name"], call] }
    flow = calls.fetch("open_with_pass")

    assert_equal ["flow", nil, nil], flow.values_at("kind", "verb", "aggregate")
    assert_equal ["Crossings::Schedule creates", "Passes::UseRides changes", "Crossings::Board changes"], flow["parts"].map { |part| part.values_at("operation", "verb").join(" ") }
    assert_equal({ "name" => "sailing_id", "from" => { "input" => nil, "part" => 1, "answer" => "sailing_id" } }, flow["parts"][2]["takes"][0])
    assert_equal({ "input" => "pass_id", "part" => nil, "answer" => nil }, flow["answers"].find { |answer| answer["name"] == "pass_id" }["from"])
    assert_equal [nil, 1, 2, 2, 3, 3], flow["refusals"].map { |one| one["part"] }
    assert_equal ["listing", "Crossings::Sailing"], calls.fetch("sailings").values_at("kind", "aggregate")
    assert_equal ["Sailing"], found["modules"][0]["machines"].map { |machine| machine["aggregate"] }
    # As in the text.
    text, = pnk("explain", "Crossings")
    calls.each_value { |call| call["refusals"].each { |one| assert_includes text, ":#{one["code"]}" } }
  end

  # On the file descriptor, so that a process of the app's is covered too.
  def test_what_the_app_prints_is_on_standard_error
    change(USE, GUARD, "(puts('guard'); STDOUT.puts('constant'); $stdout.write(\"dollar\\n\"); system('echo child'); #{GUARD})")
    # A guard that starts a program is searched at most (#416).
    change(AGGREGATE, "refusal: :not_enough_rides", "refusal: :not_enough_rides, accept: :searched, because: \"the guard starts a program\"")
    File.write("#{@folder}/app.rb", "#{File.read("#{@folder}/app.rb")}puts 'at load'\nat_exit { puts 'at exit'; system('echo last') }\n")
    said = ["guard", "constant", "dollar", "child", "at load", "at exit", "last"]
    %w[check explain].each do |command|
      document(0, command, "--json")
      said.each { |line| assert_includes @said.lines(chomp: true), line }
    end
    # Nor does a thread of the app print beside the document once it is written.
    out, err, = Open3.capture3(*PNK[0, 3], "-e", 'require "pinky-cli"; Pinky::Internal::CLI.run(%w[check --json]); puts "after"; system("echo later")', chdir: @folder)
    assert_equal 1, out.lines.size, out
    assert_equal %w[after later], err.lines(chomp: true) & %w[after later]
    # Without --json, it is where it was.
    out, = pnk("check")
    said.each { |line| assert_includes out.lines(chomp: true), line }
  end

  def test_an_app_that_ends_the_program
    whole = File.read("#{@folder}/app.rb")
    File.write("#{@folder}/app.rb", "#{whole}exit 0\n")
    assert_match(/ends the program with exit code 0/, document(2, "check", "--json")["error"])
    # A thread ends it while the app loads. The app waits for that: 60 seconds only if it never comes.
    File.write("#{@folder}/app.rb", "#{whole}$loading = Queue.new\nThread.new { $loading.pop; exit 0 }\n$loading << 1\nsleep 60\n")
    assert_match(/ends the program/, document(2, "check", "--json")["error"])
    # While the search runs: Ruby raises it in the thread that prints.
    File.write("#{@folder}/app.rb", "#{whole}$go = Queue.new\nThread.new { $go.pop; exit 0 }\n")
    use = File.read("#{@folder}/#{USE}")
    change(USE, GUARD, "$go << 1; sleep 0.001\n      #{GUARD}")
    assert_equal "The program was ended while pnk was running.", document(2, "check", "--json")["error"]
    File.write("#{@folder}/#{USE}", use)
    File.write("#{@folder}/app.rb", "#{whole}at_exit { exit 0 }\n")
    document(0, "check", "--json")
    File.write("#{@folder}/app.rb", whole)
    change(USE, GUARD, "(exit(0); #{GUARD})")
    assert_includes document(1, "check", "--json")["problems"].map { |problem| problem["kind"] }, "error"
  end

  # A program gets a document, and a person who looks still gets the words.
  def test_a_failure_is_a_document_too
    { ["check", "Nope", "--json"] => /\AThe app has no module Nope\.\z/, ["check", "--json", "Nope"] => /no module Nope/, ["check", "--json", "--json"] => /takes the name of one module/,
      ["explain", "a", "b", "--json"] => /takes the name of one module/ }.each do |arguments, words|
      found = document(2, *arguments)
      assert_match(words, found["error"])
      refute_nil found["next"]
      assert_includes @said, "#{found["error"]}\nNext: #{found["next"]}\n"
    end
    File.write("#{@folder}/app.rb", "raise 'broken'\n")
    assert_match(/\AThe app doesn't load: broken \(RuntimeError, at app\.rb:1\)/, document(2, "check", "--json")["error"])
    File.delete("#{@folder}/app.rb")
    assert_match(/no app\.rb/, document(2, "explain", "--json")["error"])
  end

  # A bug in Pinky, too.
  def test_an_error_of_pinky_is_a_document
    out, err, status = Open3.capture3(*PNK[0..2], "-e", 'require "pinky-cli"; D = Pinky::Internal::CLI::Document; exit D.print("check") { puts "stray"; raise NoMethodError, "oh" }')

    assert_equal [2, "pnk check failed: oh (NoMethodError)", "report this to Pinky."], [status.exitstatus, *JSON.parse(out).values_at("error", "next")]
    assert_match(/stray.*NoMethodError/m, err)
  end

  def test_a_text_and_its_next_steps
    { "One.\nNext: do it." => ["One.", "do it."], "One.\nTwo." => ["One.\nTwo.", nil], "Next: only this." => [nil, "only this."],
      "  One.\n  Next: this,\n        or that.\nTwo.\nNext: the other." => ["  One.\nTwo.", "this, or that.\nthe other."], nil => [nil, nil] }.each do |text, (message, next_step)|
      assert_equal({ message:, next: next_step }, Document.told(text))
    end
  end
end
