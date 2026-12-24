# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

class FieldTest < Minitest::Test
  Field = Pinky::Internal::Field

  def test_the_types_of_v010
    assert_equal [Integer, String, Pinky::Id], Field::TYPES
  end

  def test_any_other_type_is_refused_when_declared
    [Float, Rational, Symbol, Hash, "Integer"].each do |type|
      assert_raises(ArgumentError) { Field.declare(:x, type) }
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

  def test_an_id_is_a_pinky_id
    pass = Field.declare(:pass_id, Pinky::Id)

    assert_nil pass.problem(Pinky::Internal.id("p1"))
    assert_match(/pass_id must be an id/, pass.problem("p1"))
  end

  def test_limits_are_integers_and_in_order
    assert_raises(ArgumentError) { Field.declare(:x, Integer, min: 0.5) }
    assert_raises(ArgumentError) { Field.declare(:x, Integer, max: true) }
    assert_raises(ArgumentError) { Field.declare(:x, Integer, min: 2, max: 1) }
    assert_equal 2, Field.declare(:x, Integer, min: 2, max: 2).max
  end

  def test_only_an_integer_has_limits
    assert_raises(ArgumentError) { Field.declare(:x, String, max: 10) }
    assert_raises(ArgumentError) { Field.declare(:x, Pinky::Id, min: 1) }
  end

  def test_a_name_is_a_symbol
    assert_raises(ArgumentError) { Field.declare("x", Integer) }
  end
end
