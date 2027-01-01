# frozen_string_literal: true

require "minitest/autorun"
require_relative "../app"

# A test calls the module as anyone would. Pinky.from_empty gives each one an empty store of its own.
class PassesTest < Minitest::Test
  def test_rides_are_used_up
    Pinky.from_empty do
      id = Passes.issue(rides: 10).value[:pass_id]
      Passes.use_rides(pass_id: id, rides: 3)

      assert_equal 7, Passes.show_pass(pass_id: id).value[:rides_left]
    end
  end

  def test_a_pass_without_enough_rides_is_refused
    Pinky.from_empty do
      id = Passes.issue(rides: 2).value[:pass_id]
      answer = Passes.use_rides(pass_id: id, rides: 3)

      refute answer.ok?
      assert_equal :not_enough_rides, answer.refusal.code
      assert_equal 2, Passes.show_pass(pass_id: id).value[:rides_left]
    end
  end
end
