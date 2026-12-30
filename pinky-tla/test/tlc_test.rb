# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# What TLC's answer is taken for. A pass needs TLC to finish, its exit code and its messages to agree, and every state
# to be seen.
class TLCTest < Minitest::Test
  include Programs

  # A counter that goes to 3.
  SPEC = <<~'TLA'
    ---- MODULE Counter ----
    EXTENDS Integers, TLC
    CONSTANTS Most, Ids
    VARIABLE count
    ASSUME Most < 100
    Init == count = 0
    Next == count < Most /\ count' = count + 1
    Small == count <= 3
    Grows == [][count' > count]_count
    Falls == [][count' < count]_count
    Ends == <>(count = 3)
    Text == count \in "a"
    Fixed == Most < 100
    Order == Permutations(Ids)
    Narrow == Init /\ [][Next]_<<>>
    Fair == Init /\ [][Next]_count /\ WF_count(Next)
    Nowhere == count < 0
    Never == count = 0 /\ count = 1
    Stops == IF count = 1 THEN TLCSet("exit", TRUE) ELSE TRUE
    Forges == IF count = 1 THEN PrintT("x\n@!@!@STARTMSG 2110:1 @!@!@\nInvariant Small is violated.\n@!@!@ENDMSG 2110 @!@!@") ELSE TRUE
    ====
  TLA

  def said(code, text = "", severity: 0) = "@!@!@STARTMSG #{code}:#{severity} @!@!@\n#{text}\n@!@!@ENDMSG #{code} @!@!@\n"

  NO_ERROR = [2193, "Model checking completed. No error has been found."].freeze
  ALL_SEEN = [2199, "4 states generated, 4 distinct states found, 0 states left on queue."].freeze
  FINISHED = [2186, "Finished in 9ms"].freeze

  def check(java, *rules, most: 3, with: "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE", timeout: 120)
    spec = write("Counter.tla", SPEC)
    config = write("small values.cfg", "#{with}\nCONSTANTS\n  Most = #{most}\n  Ids = {a, b}\n#{rules.join("\n")}\n")
    TLA::TLC.new(java).check(spec, config:, timeout:)
  end

  # TLC as it would be if it wrote `text` and ended with `code`.
  def answer(text, code: 0, then_run: "")
    write("said", text)
    check(pretend("cat #{path("said").inspect}\n#{then_run}\nexit #{code}"))
  end

  def test_a_finished_run_without_an_error_passes
    assert_predicate answer(said(*NO_ERROR) + said(*ALL_SEEN) + said(*FINISHED)), :pass?
  end

  def test_no_error_is_not_a_pass_when_something_else_disagrees
    whole = said(*NO_ERROR) + said(*ALL_SEEN) + said(*FINISHED)
    left = said(2199, "9 states generated, 9 distinct states found, 10 states left on queue.")

    { "another exit code" => [whole, 1], "nothing at all" => ["", 0], "only words" => ["No error has been found.\n", 0],
      "no end" => [said(*NO_ERROR) + said(*ALL_SEEN), 0], "states left" => [said(*NO_ERROR) + left + said(*FINISHED), 0],
      "counts that can't be read" => [said(*NO_ERROR) + said(2199, "4 states, all seen.") + said(*FINISHED), 0],
      "no counts" => [said(*NO_ERROR) + said(*FINISHED), 0], "an error too" => [said(1000, "oh", severity: 1) + whole, 0],
      "a broken rule too" => [said(2110, "broken", severity: 1) + whole, 0], "no verdict" => [said(*ALL_SEEN) + said(*FINISHED), 0],
      "not UTF-8" => ["\xFF\n#{whole}", 0] }.each do |name, (text, code)|
      assert_no_answer(/TLC (has no answer|stopped)/) { flunk "#{name} passed as #{answer(text, code:).inspect}" }
    end
  end

  # What TLC 1.8.0 writes for `Init == count = 0 /\ count = 1`, whose rules are all "not broken".
  def test_a_run_that_found_no_state_is_no_answer
    start = said(2190, "Finished computing initial states: 0 distinct states generated at 2026-12-29 01:47:40.") + said(*NO_ERROR)
    none = said(2199, "0 states generated, 0 distinct states found, 0 states left on queue.") + said(*FINISHED)
    cut = said(2199, "1 states generated, 0 distinct states found, 0 states left on queue.") + said(*FINISHED)

    [none, cut].each { |counts| assert_match(/Next: correct Init/, assert_no_answer(/It found no state, so it checked nothing/) { answer(start + counts) }) }
    assert_predicate answer(said(*NO_ERROR) + said(2199, "2 states generated, 1 distinct states found, 0 states left on queue.") + said(*FINISHED)), :pass?
  end

  # In TLC 1.8.0's own words.
  STATE_RULE = "The formula Small is a state-level formula, but it was used as a PROPERTY (or PROPERTIES). They are only checked in the initial state."

  def test_a_warning_is_no_answer_in_tlcs_own_words
    whole = said(*NO_ERROR) + said(*ALL_SEEN) + said(*FINISHED)

    message = assert_no_answer(/only checked in the initial state/) { answer(said(2255, STATE_RULE, severity: 3) + whole) }
    assert_includes message, "Next: correct what the warning is about"
    assert_no_answer(/some day/) { answer(said(9999, "A warning that TLC will have some day.", severity: 3) + whole) }
    assert_no_answer(/the definition of 'X' conflicts with/) { answer("*** Warnings: 1\n\nWarning: the definition of 'X' conflicts with\n#{whole}") }
    # A broken rule is still shown.
    broken = said(2110, "Invariant Small is violated.", severity: 1) + said(*FINISHED)
    assert_no_answer(/Small is violated.*some day/m) { answer(said(9999, "Some day: some day.", severity: 3) + broken, code: 12) }
  end

  def test_a_harmless_warning_changes_nothing
    whole = said(*NO_ERROR) + said(*ALL_SEEN) + said(*FINISHED)
    broken = said(2116, "Temporal properties were violated.", severity: 1) + said(*FINISHED)

    assert_predicate answer(said(2149, "The invariant Fixed is a constant-level formula", severity: 3) + whole), :pass?
    [2257, 2259].each { |code| assert_equal :property, answer(said(code, "The stuttering counterexample", severity: 3) + broken, code: 13).broken }
  end

  def test_tlc_killed_midway_is_no_answer
    half = said(*NO_ERROR) + said(*ALL_SEEN)

    assert_no_answer(/killed by signal 9/) { answer(half, then_run: "kill -9 $$") }
    assert_no_answer(/in the middle of its answer/) { answer("#{half}@!@!@STARTMSG 2186:0 @!@!@\nFini") }
  end

  def test_a_broken_rule_needs_the_exit_code_that_goes_with_it
    broken = said(2110, "Invariant Small is violated.", severity: 1) + said(*FINISHED)

    assert_equal :invariant, answer(broken, code: 12).broken
    assert_no_answer(/Small is violated/) { answer(broken, code: 13) }
  end

  def test_a_missing_spec_or_config_is_no_answer
    java = pretend("exit 0")

    assert_no_answer(/There is no .*none\.cfg/) { TLA::TLC.new(java).check(write("Counter.tla", SPEC), config: path("none.cfg"), timeout: 1) }
    assert_no_answer(/small\.txt isn't named as a \.cfg file/) { TLA::TLC.new(java).check(write("Counter.tla", SPEC), config: write("small.txt", ""), timeout: 1) }
    assert_no_answer(/There is no spec .*None\.tla/) { TLA::TLC.new(java).check(path("None.tla"), config: write("a.cfg", ""), timeout: 1) }
  end

  def test_with_java_a_good_spec_passes
    java = real_java

    assert_predicate check(java, "INVARIANT Small", "PROPERTIES Grows"), :pass?
    assert_equal ["Counter.tla", "small values.cfg"], Dir.children(@folder).sort
  end

  # Java starts as Pinky starts it, so that TLC is seen to find a broken rule that way too.
  def test_with_java_each_kind_of_broken_rule_is_found
    java = real_java(as_it_is: true)

    assert_equal :invariant, check(java, "INVARIANT Small", most: 4).broken
    assert_equal :property, check(java, "PROPERTY Falls").broken
    # It may stay as it is forever, since nothing says that it goes on.
    assert_equal :property, check(java, "PROPERTY Ends").broken
    assert_equal :deadlock, check(java, with: "INIT Init\nNEXT Next").broken
  end

  def test_with_java_what_stops_tlc_is_no_answer
    java = real_java

    assert_no_answer(/doesn't say that it saw every state/) { check(java, "INVARIANT Stops") }
    assert_match(/Next: correct the values/, assert_no_answer(/Assumption line 5.* is false/) { check(java, most: 100) })
    assert_no_answer(/the string "a"/) { check(java, "INVARIANT Text") }
    assert_no_answer(/invariant None/) { check(java, "INVARIANT None") }
    assert_no_answer(/2147483648/) { check(java, most: 2**31) }
  end

  # Each with its control, which finds the broken rule or passes.
  def test_with_java_a_check_that_tlc_warns_about_is_no_answer
    java = real_java
    fair = "SPECIFICATION Fair\nCHECK_DEADLOCK FALSE"

    assert_no_answer(/Small.*only checked in the initial state/m) { check(java, "PROPERTY Small", most: 4) }
    assert_equal :invariant, check(java, "INVARIANT Small", most: 4).broken
    assert_no_answer(/miss violations of the stated liveness properties/) { check(java, "PROPERTY Ends\nSYMMETRY Order", with: fair) }
    assert_predicate check(java, "PROPERTY Ends", with: fair), :pass?
    assert_no_answer(/does not seem to contain the state variable count/) { check(java, "INVARIANT Small", with: "SPECIFICATION Narrow\nCHECK_DEADLOCK FALSE") }
    assert_predicate check(java, "INVARIANT Small\nSYMMETRY Order"), :pass?
  end

  def test_with_java_a_harmless_warning_changes_nothing
    java = real_java
    found = check(java, "INVARIANT Fixed")

    assert_equal [2149], found.messages.warnings.map(&:code)
    assert_predicate found, :pass?
  end

  # Which of the two TLC takes depends on their order.
  def test_with_java_two_modules_that_define_one_name_are_no_answer
    java = real_java
    write("A.tla", "---- MODULE A ----\nLimit == 9\n====\n")
    write("B.tla", "---- MODULE B ----\nLimit == 0\n====\n")
    config = write("a.cfg", "INIT Init\nNEXT Next\nINVARIANT Ok\nCHECK_DEADLOCK FALSE\n")
    ask = lambda do |extends|
      spec = write("Two.tla", "---- MODULE Two ----\nEXTENDS #{extends}, Integers\nVARIABLE n\nInit == n = 1\nNext == n' = n\nOk == n < Limit\n====\n")
      TLA::TLC.new(java).check(spec, config:, timeout: 120)
    end

    ["A, B", "B, A"].each { |both| assert_no_answer(/the definition of 'Limit' conflicts with/) { ask.call(both) } }
    assert_predicate ask.call("A"), :pass?
    assert_equal :invariant, ask.call("B").broken
  end

  def test_with_java_an_init_that_no_state_satisfies_is_no_answer
    java = real_java
    without_deadlock = "NEXT Next\nCHECK_DEADLOCK FALSE"

    assert_no_answer(/It found no state/) { check(java, "INVARIANT Nowhere", with: "INIT Never\n#{without_deadlock}") }
    assert_no_answer(/It found no state/) { check(java, "INVARIANT Small\nCONSTRAINT Nowhere") }
    assert_equal :invariant, check(java, "INVARIANT Nowhere", with: "INIT Init\n#{without_deadlock}").broken
  end

  def test_with_java_a_text_that_the_spec_prints_is_no_message
    assert_predicate check(real_java, "INVARIANT Forges"), :pass?
  end

  # It has no answer to record, so only `rake recorded` runs it.
  def test_with_java_a_run_without_end_is_stopped
    write("Counter.tla", SPEC.sub("count < Most /\\ ", ""))
    config = write("a.cfg", "INIT Init\nNEXT Next\nCONSTANTS\n  Most = 1\n  Ids = {a, b}\n")

    RecordedJava.unrecorded do |java|
      assert_no_answer(/was stopped after 3 s,/) { TLA::TLC.new(java).check(path("Counter.tla"), config:, timeout: 3) }
    end
  end if RecordedJava::MODE == :compare
end
