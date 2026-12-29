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
    CONSTANT Most
    VARIABLE count
    ASSUME Most < 100
    Init == count = 0
    Next == count < Most /\ count' = count + 1
    Small == count <= 3
    Grows == [][count' > count]_count
    Falls == [][count' < count]_count
    Ends == <>(count = 3)
    Text == count \in "a"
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
    config = write("small values.cfg", "#{with}\nCONSTANT Most = #{most}\n#{rules.join("\n")}\n")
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
    assert_no_answer(/There is no spec .*None\.tla/) { TLA::TLC.new(java).check(path("None.tla"), config: write("a.cfg", ""), timeout: 1) }
  end

  def test_with_java_a_good_spec_passes
    java = real_java

    assert_predicate check(java, "INVARIANT Small", "PROPERTIES Grows"), :pass?
    assert_equal ["Counter.tla", "small values.cfg"], Dir.children(@folder).sort
  end

  def test_with_java_each_kind_of_broken_rule_is_found
    java = real_java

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

  def test_with_java_a_run_without_end_is_stopped
    java = real_java
    write("Counter.tla", SPEC.sub("count < Most /\\ ", ""))
    config = write("a.cfg", "INIT Init\nNEXT Next\nCONSTANT Most = 1\n")

    assert_no_answer(/was stopped after 3 s,/) { TLA::TLC.new(java).check(path("Counter.tla"), config:, timeout: 3) }
  end
end
