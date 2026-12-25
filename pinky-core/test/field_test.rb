# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

class FieldTest < Minitest::Test
  include Misdeclared

  Field = Pinky::Internal::Field

  def test_the_types_of_v010
    assert_equal [Integer, String, Pinky::Id], Field::TYPES
  end

  def test_any_other_type_is_refused_when_declared
    [Float, Rational, Symbol, Hash, "Integer"].each do |type|
      assert_misdeclared { Field.declare(:x, type) }
    end
  end

  def test_limits_are_inclusive
    passengers = Field.declare(:passengers, Integer, min: 1, max: 3)

    assert_nil passengers.problem(1)
    assert_nil passengers.problem(3)
    assert_equal "passengers must be at least 1, got 0", passengers.problem(0)
    assert_equal "passengers must be at most 3, got 4", passengers.problem(4)
  end

  def test_one_limit_alone
    assert_nil Field.declare(:x, Integer, min: 0).problem(10**30)
    assert_nil Field.declare(:x, Integer, max: 0).problem(-10**30)
  end

  def test_an_integer_is_never_a_float_nor_a_boolean
    rides = Field.declare(:rides, Integer)

    [1.0, 2.5, Rational(1), "1", true, false, nil].each do |value|
      assert_match(/rides must be an integer/, rides.problem(value), value.inspect)
    end
  end

  def test_a_string_is_a_string
    assert_nil Field.declare(:name, String).problem("")
    assert_match(/name must be a string/, Field.declare(:name, String).problem(:morning))
  end

  def test_a_string_is_utf8_or_us_ascii
    name = Field.declare(:name, String)

    ["é", "e".encode("US-ASCII"), "Québec".dup.freeze, "", -"é"].each { |text| assert_nil name.problem(text), text.inspect }
    ["ISO-8859-1", "Windows-1252", "Shift_JIS", "UTF-16LE"].each do |encoding|
      assert_equal "name must be UTF-8 text, and this text is #{encoding}", name.problem("Quebec".encode(encoding))
    end
    assert_equal "name must be UTF-8 text, and this text is ISO-8859-1", name.problem("".encode("ISO-8859-1"))
    assert_equal "name must be UTF-8 text, and this text is ASCII-8BIT", name.problem("Ana".b)
    # `strip` and other methods raise for these, inside a guard that means to refuse.
    assert_equal "name must be UTF-8 text, and this isn't valid UTF-8", name.problem("ab\xFF")
    assert_equal "name must be UTF-8 text, and this isn't valid US-ASCII", name.problem("é".dup.force_encoding("US-ASCII"))
    assert_equal "name must be UTF-8 text, and this text is UTF-7", name.problem("ab".dup.force_encoding("UTF-7"))
  end

  # The advice is one that works on the text it is given for.
  def test_the_next_step_for_a_text_says_how_to_make_it_utf8
    name = Field.declare(:name, String)

    assert_equal "encode name as UTF-8 first, for example with text.encode(\"UTF-8\")", name.next_step("é".encode("ISO-8859-1"))
    assert_match(/with text\.encode\("UTF-8"\)/, name.next_step("é".encode("UTF-16")))
    assert_match(/with text\.dup\.force_encoding\("UTF-8"\), as its bytes are UTF-8 already/, name.next_step("é".b))
    ["\xE9".b, "Qu\xE9bec", "\xE9".dup.force_encoding("US-ASCII"), "ab".dup.force_encoding("UTF-7")].each do |text|
      assert_match(/for Latin-1, text\.dup\.force_encoding\("ISO-8859-1"\)\.encode\("UTF-8"\)/, name.next_step(text))
    end
    assert_nil name.next_step("é")
    assert_nil name.next_step(:morning)
  end

  class Sure < String
    def valid_encoding? = true
  end

  def test_a_subclass_of_string_has_no_say_in_it
    assert_match(/isn't valid UTF-8/, Field.declare(:name, String).problem(Sure.new("\xFF")))
  end

  def test_an_id_is_a_pinky_id
    pass = Field.declare(:pass_id, Pinky::Id)

    assert_nil pass.problem(Pinky::Internal.id(:any, "p1"))
    assert_match(/pass_id must be an id/, pass.problem("p1"))
  end

  def test_limits_are_integers_and_in_order
    assert_misdeclared { Field.declare(:x, Integer, min: 0.5) }
    assert_misdeclared { Field.declare(:x, Integer, max: true) }
    assert_misdeclared { Field.declare(:x, Integer, min: 2, max: 1) }
    assert_equal 2, Field.declare(:x, Integer, min: 2, max: 2).max
  end

  def test_only_an_integer_has_limits
    assert_misdeclared { Field.declare(:x, String, max: 10) }
    assert_misdeclared { Field.declare(:x, Pinky::Id, min: 1) }
  end

  def test_a_name_is_a_symbol
    assert_misdeclared { Field.declare("x", Integer) }
  end
end
