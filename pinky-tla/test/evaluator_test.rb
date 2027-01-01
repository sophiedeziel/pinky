# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/evaluating"
require_relative "support/reading"

# What a spec's expressions come to with real values. EvaluatorAgainstTLCTest compares them with TLC's.
class EvaluatorTest < Minitest::Test
  include Evaluating

  # Forms.tla, as ReaderTest reads it. Its helpers have names that are used here too.
  def read_recorded
    reading = Object.new.extend(Reading)
    reading.setup
    reading.read_recorded
  ensure
    reading.teardown
  end

  # Forms.tla has every form of RFC 0016, "The part of TLA+ that Pinky reads" (ReaderTest). One that is added there has to be
  # evaluated, or left out by name, here too.
  def test_values_has_every_form_that_is_read
    used = lambda do |spec|
      look = ->(one) { [one.form == :operator ? one.value : one.form, *(one.parts + one.definitions.map(&:body)).flat_map(&look)] }
      spec.root.definitions.flat_map { |one| look.call(one.body) }.uniq
    end

    assert_operator used.call(read_recorded).size, :>, 50
    assert_empty used.call(read_recorded) - used.call(Evaluating.spec)
  end

  def test_a_label_and_a_step_are_judged_on_the_states_before_and_after
    before = { "sailing" => map(1 => record(aboard: 1, capacity: 2), 2 => record(aboard: 0, capacity: 1)), "pass" => 0 }
    right = before.merge("sailing" => map(1 => record(aboard: 2, capacity: 2), 2 => record(aboard: 0, capacity: 1)))

    assert evaluate("Step", 1, before:, after: right)
    refute evaluate("Step", 1, before:, after: before), "nobody boarded"
    refute evaluate("Step", 1, before:, after: right.merge("pass" => 1)), "the pass changed"
    refute evaluate("Step", 1, before:, after: right.merge("sailing" => map(1 => record(aboard: 2, capacity: 2)))), "the other sailing is gone"
    refute evaluate("Step", 1, before: right, after: right), "it was full"
    assert evaluate("Kept", before:, after: before)
    refute evaluate("Kept", before:, after: right)
    assert evaluate("KeptPass", before:, after: right)
  end

  # What Pinky's own module says, for which the tests have a stand-in until #180, so TLC can't be asked.
  def test_blank_sum_and_count
    { "" => true, " \t" => true, "\u00A0" => true, "\0\u00A0" => true, "a" => false, " a " => false, "\u200B" => false }.each do |text, blank|
      assert_equal blank, evaluate("Bare", text), text.inspect
    end
    assert_equal 12, evaluate("Total", set(1, 2, 3))
    assert_equal 0, evaluate("Total", set)
    # The same amount twice is added twice, since a sum goes over a function.
    assert_equal 10, evaluate("TotalOf", map(1 => 5, 2 => 5))
    assert_equal 2, evaluate("Counted", set(1, 2, 1))
    assert_equal 1, evaluate("Counted", set(set(1, 2), set(2, 1)))
  end

  # EvaluatorAgainstTLCTest asks TLC the same, and needs Java.
  def test_the_left_side_of_two_functions_joined_comes_first
    one = map(1 => 2, 3 => 5)
    other = map(1 => 3, 2 => 4)

    assert_equal({ 1 => 2, 2 => 4, 3 => 5 }, evaluate("Over", one, other).pairs)
    assert_equal({ 1 => 3, 2 => 4, 3 => 5 }, evaluate("Over", other, one).pairs)
  end

  # A divisor is judged where evaluation gets to it. The twins are the same division with nothing around it.
  def test_a_divisor_that_is_not_above_0_is_unevaluated_only_where_it_is_reached
    [0, -2].each do |divisor|
      %w[Div Mod].each do |name|
        error = assert_unevaluated(/\A(\\div|%) by a number that isn't above 0\z/, name, 5, divisor)
        assert_equal ["Values", divisor], [error.unit, error.found]
        assert_equal definition_line(name), error.line
      end
      assert_equal 0, evaluate("Guarded", 5, divisor)
      assert_equal false, evaluate("Skipped", 5, divisor)
      assert_equal 7, evaluate("Unasked", 5, divisor)
      assert_equal 102, evaluate("UnaskedToo", 5, divisor)
    end
    assert_equal [2, -3], [evaluate("Guarded", 5, 2), evaluate("Guarded", -5, 2)]
  end

  # TLC goes by the order in which it lists a set, and Pinky by nothing.
  def test_a_mistake_in_any_member_shows_whatever_the_order
    [[1, 0], [0, 1]].each do |values|
      assert_unevaluated(/div by a number/, "Quotients", set(*values))
      assert_unevaluated(/a number compared with a text|a text compared with a number/, "Same", record(a: values.first, b: 1), record(a: 5, b: "x"))
    end
    assert evaluate("Quotients", set(1, 2))
  end

  def test_what_is_left_out_on_purpose_is_named_and_has_no_value
    { "Compared" => /\ANotCompared: a list kept in a text\z/, "Followed" => /\ANotFollowed, .*: board\.rb:12\z/ }.each { |name, words| assert_unevaluated(words, name, true) }
    { "Level" => /TLCGet/, "Always" => /\[\]\[…\]_v: it is about a whole run/, "Ends" => /<>/, "Leads" => /~>: it is about a whole run/, "Often" => /\[\]<>: it is/, "Settles" => /<>\[\]: it is/, "Weak" => /WF_v/, "Strong" => /SF_v/, "vars" => /a tuple of variables/,
      "Theirs" => /\AOther!UseRides_after, a definition of another spec\z/, "UsesUnknown" => /the constant Unknown/ }.each { |name, words| assert_unevaluated(words, name) }
  end

  def test_a_name_without_a_value_is_never_given_one
    assert_unevaluated(/the variable sailing, which has no value/, "Step", 1)
    before = { "sailing" => map(1 => record(aboard: 1, capacity: 2)), "pass" => 0 }
    assert_unevaluated(/the variable after the step, sailing, which has no value/, "Step", 1, before:)
    assert_unevaluated(/the variable after the step, pass, which has no value/, "KeptPass", before:)
  end

  def test_the_line_is_that_of_the_module_where_the_mistake_is
    error = assert_unevaluated(/div by a number/, "Deep", 1)

    assert_equal ["ValuesShared", 5, 0], [error.unit, error.line, error.found]
  end

  # Values defines `listed` too, as the pass, which stays the same here. TLC says FALSE (EvaluatorAgainstTLCTest).
  def test_unchanged_of_a_name_of_a_let_is_unevaluated_and_never_another_definition_of_that_name
    before = { "sailing" => 1, "pass" => 0 }
    { "KeptByLet" => ["listed", 9], "KeptByLetAlone" => ["alone", 10] }.each do |name, (listed, line)|
      error = assert_unevaluated(/\AUNCHANGED #{listed}, a name of a LET\z/, name, before:, after: before.merge("sailing" => 2))
      assert_equal ["ValuesShared", line], [error.unit, error.line]
    end
  end

  def test_unchanged_of_a_list_with_a_name_is_followed_to_the_module_that_has_it
    before = { "sailing" => 1, "pass" => 0 }

    assert evaluate("KeptByName", before:, after: before.merge("pass" => 5))
    refute evaluate("KeptByName", before:, after: before.merge("sailing" => 2))
    error = assert_unevaluated(/the variable sailing, which has no value/, "KeptByName", after: before)
    assert_equal ["ValuesShared", 11], [error.unit, error.line]
  end

  def test_what_a_function_has_nothing_for_is_named
    assert_unevaluated(/\Aa function or a record that has nothing for "capacity"\z/, "Capacity", record(aboard: 1))
    assert_unevaluated(/\Aa function or a record that has nothing for 3\z/, "Apply", map(1 => 1), 3)
    assert_unevaluated(/\Aa function or a record that has nothing for an id\z/, "Apply", map(ONE => 1), TWO)
    assert_unevaluated(/\Aan EXCEPT for something that isn't there: "abord"\z/, "Misspelled", record(aboard: 1), 2)
  end

  # The other ways to have such a set are in EvaluatorAgainstTLCTest.
  def test_a_set_of_two_kinds_is_unevaluated_as_soon_as_it_is_made
    assert_unevaluated(/compared with/, "Union", set(1), set("a"))
    assert_unevaluated(/compared with/, "Union", evaluate("Range", 1, 10**12), set("a"))
    assert_unevaluated(/compared with/, "Union", evaluate("Union", set(1), set(2)), set("a"))
    # What is left is of one kind, or nothing.
    assert_equal ["a"], evaluate("Union", evaluate("Without", set(1), set(1)), set("a")).list
    assert_empty evaluate("Both", set, set("a")).list
  end

  # Nothing is known of what these hold, and they aren't gone over to find out.
  def test_a_set_without_an_end_or_too_large_is_joined_without_going_over_it
    assert evaluate("UnionEndless", set("a"))
    assert evaluate("Within", set, evaluate("Union", set("a"), evaluate("Union", Values::Group::NATURALS, set(1))))
    large = evaluate("Union", evaluate("Range", 1, 10**12), set(-5))

    assert_equal [true, true, false], [-5, 10**12, 0].map { |number| evaluate("In", number, large) }
    [evaluate("Both", set(1), set("a")), evaluate("Without", set(1), set("a")), evaluate("Union", evaluate("Without", set(1, 2), set(2)), set("a"))].each do |made|
      assert evaluate("Within", set, made), "TLC stops here"
      assert_unevaluated(/compared with/, "Counted", made)
    end
    assert evaluate("Within", set, evaluate("Union", set(set(1)), set(set("a")))), "TLC stops here"
  end

  # The part that compares a returned set has to expect it.
  def test_a_returned_set_can_fail_later_without_a_line
    large = evaluate("Range", 1, 2_000)

    assert_raises(Values::Unclear) { Values.same?(large, large) }
  end

  def test_two_sets_without_an_end_are_not_compared
    assert_unevaluated(/every member of Int, which has no end/, "Same", Values::Group::INTEGERS, Values::Group::NATURALS)
  end

  def test_a_set_that_is_gone_over_has_an_end_and_few_members
    assert_unevaluated(/every member of Nat, which has no end/, "Endless", 1)
    assert_equal 1_000, evaluate("Counted", evaluate("Range", 1, 1_000))
    assert_unevaluated(/a set of more than 1000 members/, "Counted", evaluate("Range", 1, 1_001))
    assert_unevaluated(/a set of more than 1000 members/, "Counted", evaluate("Subsets", evaluate("Range", 1, 10)))
    # Whether a value is in one doesn't go over it.
    assert evaluate("InRange", 10**12, 1, 10**15)
    assert evaluate("InSubsets", set(1, 99), evaluate("Range", 1, 100))
  end

  # A field with a spelling mistake would look like one that stays the same. TLC only warns, which Pinky takes for no answer.
  def test_an_except_for_what_is_not_there_is_unevaluated
    assert_unevaluated(/an EXCEPT for something that isn't there/, "Misspelled", record(aboard: 1), 2)
    assert_unevaluated(/an EXCEPT for something that isn't there/, "Twice", map(1 => 1), 2)
    assert Values.same?(record(aboard: 2), evaluate("Fields", record(aboard: 1), 2))
  end

  def test_no_two_kinds_of_values_are_compared
    kinds = [1, "a", true, ONE, set(1), record(a: 1)]
    kinds.permutation(2) do |one, other|
      assert_unevaluated(/compared with/, "Same", one, other)
      assert_unevaluated(/compared with/, "Differs", one, other)
      assert_unevaluated(/compared with/, "In", one, set(other))
      assert_unevaluated(/compared with/, "Members", one, other)
    end
    kinds.each { |one| assert evaluate("Same", one, one) }
  end

  # Whichever side has the value, the other one is asked too.
  def test_a_set_made_of_two_kinds_is_unevaluated
    both = evaluate("Union", Values::Group::NATURALS, set("a"))

    assert_unevaluated(/a number where TLA|a text where TLA|compared with/, "In", 1, both)
    assert_unevaluated(/a number where TLA|a text where TLA|compared with/, "In", "a", both)
    assert_raises(Values::Unclear) { map(1 => 1, "a" => 1) }
  end

  def test_only_true_and_false_are_conditions
    assert_unevaluated(/a number where TLA\+ needs TRUE or FALSE/, "EachTrue", set(1))
    assert_unevaluated(/a number where TLA\+ needs TRUE or FALSE/, "Not", 1)
    assert_unevaluated(/a number where TLA\+ needs TRUE or FALSE/, "If", 1, 2, 3)
    assert_equal [true, false], [evaluate("EachTrue", set(true)), evaluate("EachTrue", set(true, false))]
  end

  # Ruby's own numbers and texts, as the code has them (RFC 0016, "`Len` is only for texts that TLC and Ruby count alike").
  def test_numbers_have_no_largest_one_and_a_text_is_counted_as_ruby_does
    assert_equal 2**53, evaluate("Plus", 2**53 - 1, 1)
    assert_equal 1, evaluate("Length", "🚢")
  end

  private

  def definition_line(name) = Evaluating.spec.root.definitions.find { |one| one.name == name }.body.line
end
