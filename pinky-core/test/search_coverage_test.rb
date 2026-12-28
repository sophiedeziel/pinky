# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

# What the search did, beside what it found (#26, RFC 0004 "Levels of guarantee").
class SearchCoverageTest < Minitest::Test
  # A door that opens and shuts, is never bricked up since no operation does it, and jams behind a guard that always
  # says no. A Key can be sharpened, but no operation creates one. Enter's second part refuses a full room, after the first is accepted.
  module House
    extend Pinky::Module
    exposes :build, :open, :shut, :look, :jam, :enter, :sharpen
    exposes :step_in, to: :flows

    class Built < Pinky::Event; end
    class Opened < Pinky::Event; end
    class Shut_ < Pinky::Event; end
    class Bricked < Pinky::Event; end
    class Jammed < Pinky::Event; end
    class SteppedIn < Pinky::Event; end
    class Cut < Pinky::Event; end
    class Sharpened < Pinky::Event; end

    class Key < Pinky::Aggregate
      field :cuts, Integer

      evolve do
        creates(Cut) { |_| new(cuts: 0) }
        on Sharpened
      end
    end

    class Sharpen < Pinky::Operation
      changes Key
      emits Sharpened

      def decide(_key, _input) = [Sharpened.new]
    end

    class Door < Pinky::Aggregate
      field :inside, Integer

      machine :status, refusal: :wrong_status do
        on Built, to: :closed
        on Opened, from: :closed, to: :opened
        on Shut_, from: :opened, to: :closed
        on Jammed, from: :closed, to: :jammed
        on Bricked, from: :jammed, to: :bricked
        on SteppedIn, from: :opened
      end

      evolve do
        creates(Built) { |_| new(inside: 0) }
        on Opened
        on Shut_
        on Jammed
        on Bricked
        on(SteppedIn) { |door, _| door.with(inside: door.inside + 1) }
      end
    end

    class Build < Pinky::Operation
      creates Door
      emits Built

      def decide(_input) = [Built.new]
    end

    class Open < Pinky::Operation
      changes Door
      emits Opened

      def decide(_door, _input) = [Opened.new]
    end

    class Shut < Pinky::Operation
      changes Door
      emits Shut_

      requires("the door is a door", refusal: :no_door) { |_door, _input| true }

      def decide(_door, _input) = [Shut_.new]
    end

    class Look < Pinky::Operation
      reads Door
      answers :inside
    end

    class Jam < Pinky::Operation
      changes Door
      emits Jammed

      requires("the hinge is rusty", refusal: :oiled) { |_door, _input| false }

      def decide(_door, _input) = [Jammed.new]
    end

    class StepIn < Pinky::Operation
      changes Door
      emits SteppedIn

      requires("the room is empty", refusal: :taken) { |door, _input| door.inside.zero? }

      def decide(_door, _input) = [SteppedIn.new]
    end

    class Enter < Pinky::Flow
      part Open
      part StepIn
    end
  end

  # Its flow is always refused by its second part, so neither part is ever accepted.
  module Barred
    extend Pinky::Module
    exposes :build, :enter
    exposes :open, :step_in, to: :flows

    class Built < Pinky::Event; end
    class Opened < Pinky::Event; end

    class Door < Pinky::Aggregate
      field :inside, Integer

      evolve do
        creates(Built) { |_| new(inside: 0) }
        on Opened
      end
    end

    class Build < Pinky::Operation
      creates Door
      emits Built

      def decide(_input) = [Built.new]
    end

    class Open < Pinky::Operation
      changes Door
      emits Opened

      def decide(_door, _input) = [Opened.new]
    end

    class StepIn < Pinky::Operation
      changes Door
      emits Opened

      requires("the bar is off", refusal: :barred) { |_door, _input| false }

      def decide(_door, _input) = [Opened.new]
    end

    class Enter < Pinky::Flow
      part Open
      part StepIn
    end
  end

  HOUSE = Pinky::Internal::Search.run(House)
  BARRED = Pinky::Internal::Search.run(Barred)

  def coverage = HOUSE.coverage

  def guard(operation) = [operation, operation.guards.fetch(0)]

  # Aggregates and events are private to their module.
  def door = House.const_get(:Door)

  def lines = coverage.moves.map { |kind, move| [kind, move.event] }

  def test_a_kind_that_no_call_creates_is_not_created
    assert_equal [door], coverage.created
  end

  def test_a_status_that_no_line_can_reach_is_not_recorded
    assert_equal [[door, :closed], [door, :opened]], coverage.statuses
  end

  # StepIn is offered, and accepted as a part of Enter. Jam is exposed and always refused, and Sharpen has no key.
  def test_accepted_are_the_calls_and_the_parts_of_accepted_flows
    assert_equal [House::Build, House::Open, House::Look, House::Shut, House::Enter, House::StepIn].sort_by(&:name),
                 coverage.accepted.sort_by(&:name)
  end

  def test_the_parts_of_a_refused_flow_are_not_accepted
    assert_equal [Barred::Build], BARRED.coverage.accepted
    assert_equal [guard(Barred::StepIn)], BARRED.coverage.refused
  end

  # Shut's guard never refuses, and the status guard, which refuses Open on an opened door, isn't a written one.
  def test_refused_are_the_written_guards_that_said_no_alone_or_inside_a_flow
    assert_equal [guard(House::Jam), guard(House::StepIn)].sort_by { |operation, _| operation.name },
                 coverage.refused.sort_by { |operation, _| operation.name }
  end

  def test_moves_are_the_lines_that_accepted_steps_took
    taken = %i[Built Opened Shut_ SteppedIn].map { |event| [door, House.const_get(event)] }

    assert_equal taken.sort_by(&:to_s), lines.sort_by(&:to_s)
  end

  def test_two_searches_give_the_same_coverage
    assert_equal coverage, Pinky::Internal::Search.run(House).coverage
  end
end
