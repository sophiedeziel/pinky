# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/action"
require_relative "support/evaluating"

# What the form of an action says of a call. The actions are those of Values.tla, which was recorded, so no test starts Java.
class ActionTest < Minitest::Test
  include Evaluating

  Action = TLA::Conformance::Action

  def read(name)
    root = Evaluating.spec.root
    Action.new(TLA::Contents::Text.new(Evaluating.spec), root, root.definitions.find { |one| one.name == name } || flunk("no #{name}"))
  end

  def assert_refused(words, *names)
    names.each do |name|
      error = assert_raises(TLA::NoAnswer, name) { read(name) }
      assert_match(/\AValues\.tla:\d+: Pinky can't compare #{name} with the code: /, error.message)
      assert_match(words, error.message, name)
    end
  end

  # What each way gives, as the number of its conditions and its variables.
  def ways(name) = read(name).ways.map { |way| [way.conditions.size, way.values.keys.sort] }

  ALL = %w[pass sailing].freeze

  def test_the_conditions_come_in_order_and_each_variable_has_one_value
    assert_equal %w[invalid_input not_found not_boarding full], read("Board").conditions.map(&:label)
    %w[Board Board_in_a_let Board_quiet_there Board_over].each { |name| assert_equal [[0, ALL]], ways(name), name }
  end

  # What a called definition asks is read in its own names, and given what the call gives.
  def test_the_conditions_of_a_called_definition_are_read
    asked = read("Board_asked").conditions

    assert_equal %w[not_found not_boarding], asked.map(&:label)
    asked.each { |one| assert_equal({ "boats" => [:variable, "sailing"], "id" => [:parameter, "a"] }, one.names.transform_values { |given| [given.form, given.value] }) }
  end

  def test_each_way_has_its_own_conditions
    { "Board_if" => [[1, ALL]] * 2, "Board_ways" => [[1, ALL]] * 2, "Board_ways_crossed" => [[1, ALL]] * 3, "Sail_or_one_more" => [[0, ALL]] * 2 }.each { |name, expected| assert_equal expected, ways(name), name }
  end

  # In TLA+ the second value is a condition: with another one, the action can't be taken.
  def test_a_variable_that_is_given_twice_has_to_be_given_the_same
    %w[Board_twice Board_twice_the_same].each do |name|
      way = read(name).ways.fetch(0)
      assert_equal [["=", 2]], way.conditions.map { |one| [one.value, one.parts.size] }, name
      assert_same way.values.fetch("sailing"), way.conditions.fetch(0).parts.fetch(0), name
    end
  end

  def test_what_leaves_a_variable_free_is_no_answer
    assert_refused(/it doesn't say what pass becomes\.$/, "Board_quiet", "Board_and_no_word_of_the_pass")
    assert_refused(/it doesn't say what sailing becomes on each way/, "Board_or_one_way")
    assert_refused(/it doesn't say what (sailing|pass) becomes on each way/, "Board_if_one_way", "Board_and_the_pass_or_three", "Board_and_the_pass_if_not_three")
    assert_refused(/the new value of sailing reads the state after the call, so it could be any/, "Board_pair", "Board_any_name", "Board_any_name_by_a_let", "Sail_at_least")
    assert_refused(/it doesn't give a variable one value/, "Board_in_a_set", "Board_and_no_word_of_the_others")
  end

  # printfarm's, on #380: Most_people is 5 in FormsPasses and 100 in Values, and Few_people is only in FormsPasses.
  def test_what_another_module_says_with_its_own_names_is_no_answer
    assert_refused(/it uses Fits of FormsPasses through INSTANCE, and names can mean something else there/, "Board_other")
    assert_refused(/it uses Fits_few of FormsPasses/, "Board_other_few")
    assert_refused(/it uses Few_people of FormsPasses/, "Board_other_value")
  end

  # printfarm's second one, on #380: Values EXTENDS ValuesShared, and uses it through INSTANCE too, with other boats. The name decides.
  def test_an_instance_of_an_extended_module_is_no_answer
    assert_equal [[0, ALL]], ways("Board_afloat")
    assert_refused(/it uses Afloat of ValuesShared through INSTANCE/, "Board_moved", "Board_moved_through", "Board_moved_there")
    assert_refused(/it uses Weight of ValuesShared through INSTANCE/, "Board_moved_value", "Board_moved_let", "Board_moved_given")
  end

  # printfarm's, on #380: it named another cause.
  def test_two_calls_as_two_ways_are_no_answer
    assert_refused(/what the variables become is in another definition/, "Board_two_calls")
  end

  def test_a_condition_that_says_no_refusal_is_no_answer
    assert_refused(/a condition without a label/, "Board_without_a_label")
    assert_refused(/full reads the state after the call/, "Board_label_after")
    assert_refused(/there is a label on one way only/, "Board_label_on_one_way")
  end
end
