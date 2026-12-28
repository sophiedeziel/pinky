# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

class InputTest < Minitest::Test
  include Misdeclared

  class Board
    extend Pinky::Internal::Inputs

    input do
      field :passengers, Integer, min: 1, max: 12
      field :name, String
    end
  end

  def refusal(values)
    answer = Board.input.judge(values)
    assert_instance_of Pinky::Internal::Refusal, answer
    assert_equal :invalid_input, answer.code
    answer
  end

  def test_input_that_fits_is_a_value
    input = Board.input.judge(passengers: 2, name: "Ana")

    assert_equal [2, "Ana"], [input.passengers, input.name]
    assert_predicate input, :frozen?
    assert_equal input, input.with(passengers: 2)
  end

  def test_a_wrong_type_is_refused
    assert_equal "passengers must be an integer, got 2.0", refusal(passengers: 2.0, name: "Ana").message
    assert_equal "passengers must be an integer, got true", refusal(passengers: true, name: "Ana").message
  end

  def test_a_value_outside_its_limits_is_refused
    assert_equal "passengers must be at least 1, got 0", refusal(passengers: 0, name: "Ana").message
    assert_equal "passengers must be at most 12, got 13", refusal(passengers: 13, name: "Ana").message
  end

  def test_a_text_that_is_not_utf8_is_refused
    texts = ["ISO-8859-1", "Windows-1252", "Shift_JIS", "UTF-16LE"].map { |encoding| "Ana".encode(encoding) }
    [*texts, "Qu\xE9bec", "Ana".b, "Ana".dup.force_encoding("UTF-7"), "Ana".encode("UTF-16")].each do |name|
      refused = refusal(passengers: 2, name:)
      assert_equal :invalid_input, refused.code
      assert_match(/\Aname must be UTF-8 text, and /, refused.message)
      assert_match(/\AEncode name as UTF-8 first, .*, and call again\.\z/, refused.next)
    end
    ["Ana", "Zoé".dup.freeze, "Ana".encode("US-ASCII")].each { |name| assert_equal name, Board.input.judge(passengers: 2, name:).name }
  end

  def test_a_missing_input_is_refused
    assert_equal "name is missing", refusal(passengers: 2).message
  end

  def test_an_unknown_input_is_refused
    assert_equal "rides is not known here", refusal(passengers: 2, name: "Ana", rides: 1).message
  end

  def test_a_misspelled_input_suggests_the_right_name
    suggestion = "nmae is not known here. Did you mean name?"

    assert_equal suggestion, refusal(passengers: 2, nmae: "Ana").message
    assert_equal suggestion, refusal(passengers: 2, name: "Ana", nmae: "Ana").message
  end

  def test_an_input_that_resembles_nothing_gets_no_suggestion
    assert_equal "name is missing", refusal(passengers: 2, colour: "red").message
    assert_equal "colour is not known here", refusal(passengers: 2, name: "Ana", colour: "red").message
  end

  def test_the_first_field_wrong_in_declared_order_gives_the_answer
    assert_equal "passengers is missing", refusal(name: 7).message
  end

  def test_a_refusal_says_what_to_do_next
    assert_equal "Correct the input, and call again.", refusal({}).next
  end

  def test_the_input_is_declared_as_plain_data
    assert_equal [[:passengers, Integer, 1, 12, nil], [:name, String, nil, nil, nil]], Board.input.fields.map(&:deconstruct)
  end

  def test_an_input_with_no_field_takes_nothing
    takes_nothing = Class.new { extend Pinky::Internal::Inputs }

    assert_equal takes_nothing.input.new, takes_nothing.input.judge({})
    assert_equal :invalid_input, takes_nothing.input.judge(rides: 1).code
  end

  def test_no_input_may_be_called_pinky
    error = assert_misdeclared { Class.new { extend Pinky::Internal::Inputs }.input { field :pinky, String } }
    assert_match(/pinky/, error.message)
  end

  def test_the_check_on_names_is_there_for_a_flow_s_renames
    assert_nil Pinky::Internal::Names.check_input(:passengers)
    assert_misdeclared { Pinky::Internal::Names.check_input(:pinky) }
  end

  module Tasks
    class AddTask < Pinky::Operation
      input { field :title, String }
    end
    Added = AddTask.input.new(title: "a")
  end

  # What Ruby says of a misspelled field, in a guard or in decide.
  def test_an_input_is_named_after_its_operation
    error = assert_raises(NoMethodError) { Tasks::Added.titel }

    assert_includes error.message, "the input of InputTest::Tasks::AddTask"
    refute_includes error.message, "#<Class:"
    assert_nil Class.new(Pinky::Operation) { input { field :title, String } }.input.name
  end
end
