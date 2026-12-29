# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

class IdTest < Minitest::Test
  def test_an_app_does_not_build_an_id
    assert_raises(NoMethodError) { Pinky::Id.new("p1") }
  end

  def test_ids_compare_by_value
    assert_equal Pinky::Internal.id(:pass, "p1"), Pinky::Internal.id(:pass, "p1")
    assert_equal Pinky::Internal.id(:pass, "p1").hash, Pinky::Internal.id(:pass, "p1").hash
    refute_equal Pinky::Internal.id(:pass, "p1"), Pinky::Internal.id(:pass, "p2")
    refute_equal Pinky::Internal.id(:pass, "p1"), "p1"
  end

  def test_ids_of_two_kinds_are_never_equal
    pass, sailing = Pinky::Internal.id(:pass, "1"), Pinky::Internal.id(:sailing, "1")

    refute_equal pass, sailing
    assert_equal 2, { pass => 1, sailing => 2 }.size
  end

  def test_an_id_is_immutable
    assert_predicate Pinky::Internal.id(:pass, "p1"), :frozen?
  end
end
