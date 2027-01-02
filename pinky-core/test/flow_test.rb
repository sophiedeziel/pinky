# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

# Flows of RFC 0008's ferry company and of a shop's checkout: several operations as one transaction (RFC 0004).
class FlowTest < Minitest::Test
  include Misdeclared

  module Passes
    extend Pinky::BoundedContext
    exposes :issue, :show_pass
    exposes :use_rides, to: :flows

    class PassIssued < Pinky::Event
      field :rides, Integer
    end

    class RidesUsed < Pinky::Event
      field :rides, Integer
    end

    class Pass < Pinky::Aggregate
      field :rides_left, Integer

      invariant("a pass never has fewer than zero rides left", refusal: :not_enough_rides) { |pass| pass.rides_left >= 0 }

      evolve do
        creates(PassIssued) { |event| new(rides_left: event.rides) }
        on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
      end
    end

    class Issue < Pinky::Operation
      creates Pass
      emits PassIssued
      input { field :rides, Integer, min: 1 }

      def decide(input) = [PassIssued.new(rides: input.rides)]
    end

    class UseRides < Pinky::Operation
      changes Pass
      emits RidesUsed
      input { field :rides, Integer, min: 1 }

      requires("the pass has enough rides", refusal: :not_enough_rides,
                                            next: "Buy more rides, or board fewer passengers.") { |pass, input| input.rides <= pass.rides_left }

      def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
    end

    class ShowPass < Pinky::Operation
      reads Pass
      answers :rides_left
    end
  end

  module Crossings
    extend Pinky::BoundedContext
    exposes :schedule, :board_with_pass, :board_twice, :show_sailing

    class SailingScheduled < Pinky::Event
      field :capacity, Integer
    end

    class PassengersBoarded < Pinky::Event
      field :passengers, Integer
    end

    class Sailing < Pinky::Aggregate
      field :capacity, Integer
      field :aboard, Integer

      invariant("no more passengers are aboard than the ferry carries", refusal: :full) { |s| s.aboard <= s.capacity }

      evolve do
        creates(SailingScheduled) { |event| new(capacity: event.capacity, aboard: 0) }
        on(PassengersBoarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
      end

      def places_left = capacity - aboard
    end

    class Schedule < Pinky::Operation
      creates Sailing
      emits SailingScheduled
      input { field :capacity, Integer, min: 1 }

      def decide(input) = [SailingScheduled.new(capacity: input.capacity)]
    end

    class Board < Pinky::Operation
      changes Sailing
      emits PassengersBoarded
      input { field :passengers, Integer, min: 1 }

      requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.places_left }

      def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers)]
    end

    class ShowSailing < Pinky::Operation
      reads Sailing
      answers :aboard
    end

    class BoardWithPass < Pinky::Flow
      part Passes::UseRides, rides: :passengers # the flow's input `passengers` is this part's `rides`
      part Board

      ensures("every passenger who boards uses one ride") do |before, after, _input|
        before.pass.rides_left - after.pass.rides_left == after.sailing.aboard - before.sailing.aboard
      end
    end

    # The second part sees the sailing as the first one left it.
    class BoardTwice < Pinky::Flow
      part Board, passengers: :first
      part Board, passengers: :second

      ensures("both groups are aboard") do |before, after, input|
        after.sailing.aboard == before.sailing.aboard + input.first + input.second
      end
    end
  end

  def test_the_ferry_boards_with_a_pass
    Pinky.from_empty do
      pass, sailing = ids

      answer = Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 2)

      assert_equal({ pass_id: pass, sailing_id: sailing }, answer.value)
      assert_equal [8, 2], [rides_left(pass), aboard(sailing)]
    end
  end

  def test_a_full_ferry_gives_the_rides_back
    Pinky.from_empty do
      pass, sailing = ids(capacity: 3)

      answer = Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 4)

      assert_equal :full, answer.refusal.code
      assert_equal [10, 0], [rides_left(pass), aboard(sailing)]
    end
  end

  def test_a_refused_first_part_is_the_answer
    Pinky.from_empty do
      pass, sailing = ids(rides: 1)

      refusal = Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 2).refusal

      assert_equal [:not_enough_rides, "Buy more rides, or board fewer passengers."], [refusal.code, refusal.next]
    end
  end

  # The code and next: are the part's own, and the message names the part before its own words.
  def test_a_refusal_names_the_part_that_refused_in_its_message
    Pinky.from_empty do
      pass, sailing = ids(rides: 1, capacity: 3)

      assert_equal "in UseRides: needs: the pass has enough rides",
                   Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 2).refusal.message
      assert_equal :full, Crossings.board_twice(sailing_id: sailing, first: 2, second: 2).refusal.code
      assert_match(/\Ain Board: /, Crossings.board_twice(sailing_id: sailing, first: 2, second: 2).refusal.message)
    end
  end

  def test_a_later_part_sees_the_events_of_an_earlier_one_on_the_same_aggregate
    Pinky.from_empty do
      _, sailing = ids(capacity: 5)

      assert_predicate Crossings.board_twice(sailing_id: sailing, first: 3, second: 2), :ok?
      assert_equal 5, aboard(sailing)
      assert_equal :full, Crossings.board_twice(sailing_id: sailing, first: 0 + 1, second: 1).refusal.code
      assert_equal 5, aboard(sailing)

      _, other = ids(capacity: 5)
      assert_equal :full, Crossings.board_twice(sailing_id: other, first: 3, second: 3).refusal.code
      assert_equal 0, aboard(other), "the first group gets off again"
    end
  end

  def test_the_flow_asks_for_what_its_parts_need
    assert_equal %i[pass_id passengers sailing_id], Crossings::BoardWithPass.plan.input.fields.map(&:name)
    assert_equal %i[sailing_id first second], Crossings::BoardTwice.plan.input.fields.map(&:name)
    assert_equal 1, Crossings::BoardWithPass.plan.input.fields.find { |f| f.name == :passengers }.min
  end

  def test_the_input_is_judged_once_at_the_start
    Pinky.from_empty do
      pass, sailing = ids
      [{ pass_id: pass, passengers: 2 }, { sailing_id: sailing, pass_id: pass, passengers: 0 },
       { sailing_id: pass, pass_id: pass, passengers: 1 }, { sailing_id: sailing, pass_id: pass, passengers: "2" },
       { sailing_id: sailing, pass_id: pass, passengers: 1, rides: 1 }].each do |values|
        answer = Crossings.board_with_pass(**values)
        assert_equal :invalid_input, answer.refusal.code, values.inspect
      end
      assert_equal "sailing_id is missing", Crossings.board_with_pass(pass_id: pass, passengers: 2).refusal.message
      assert_equal "rides is not known here", Crossings.board_with_pass(sailing_id: sailing, pass_id: pass, passengers: 1, rides: 1).refusal.message
      assert_equal "every input is given by name, such as pass_id: …", Crossings.board_with_pass(1).refusal.message
      assert_equal [10, 0], [rides_left(pass), aboard(sailing)]
    end
  end

  def test_an_aggregate_that_does_not_exist_is_not_found
    Pinky.from_empty do
      pass, = ids
      gone = Pinky.from_empty { Crossings.schedule(capacity: 1).value.fetch(:sailing_id) }

      assert_equal :not_found, Crossings.board_with_pass(sailing_id: gone, pass_id: pass, passengers: 1).refusal.code
      assert_equal 10, rides_left(pass)
    end
  end

  def ids(rides: 10, capacity: 10)
    [Passes.issue(rides:).value.fetch(:pass_id), Crossings.schedule(capacity:).value.fetch(:sailing_id)]
  end

  def rides_left(pass) = Passes.show_pass(pass_id: pass).value.fetch(:rides_left)
  def aboard(sailing) = Crossings.show_sailing(sailing_id: sailing).value.fetch(:aboard)
end
