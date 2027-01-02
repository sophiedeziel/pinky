# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

# What the search did, beside what it found (#26, RFC 0004 "Levels of guarantee").
class SearchCoverageTest < Minitest::Test
  # A door that opens and shuts, is never bricked up since no operation does it, and jams behind a guard that always
  # says no. A Key can be sharpened, but no operation creates one. Enter's second part refuses a full room, after the first is accepted.
  module House
    extend Pinky::BoundedContext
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
    extend Pinky::BoundedContext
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

  # Two lamps, so that every call on one lamp is made again from each state of the other: the search plays it once,
  # and knows it after (#117). Nap takes a line of the machine and leaves the lamp as it was, so it reaches no new
  # state. Glow is only ever a part of Flash. Burn breaks two rules at once. NAPS and GLOWS keep each time the app's
  # own decide ran.
  NAPS = []
  GLOWS = []

  module Lamps
    extend Pinky::BoundedContext
    exposes :make, :nap, :dim, :flash, :burn
    exposes :glow, to: :flows

    class Made < Pinky::Event; end
    class Napped < Pinky::Event; end
    class Dimmed < Pinky::Event; end
    class Glowed < Pinky::Event; end
    class Burned < Pinky::Event; end

    class Lamp < Pinky::Aggregate
      field :heat, Integer

      invariant("a lamp is never hot") { |lamp| lamp.heat < 9 }
      invariant("a lamp is never very hot") { |lamp| lamp.heat < 8 }

      machine :status, refusal: :wrong_status do
        on Made, to: :up
        on Napped, from: :up, to: :up
        on Dimmed, from: :up, to: :dim
        on Glowed, from: :dim, to: :lit
        on Burned, from: :lit
      end

      evolve do
        creates(Made) { |_| new(heat: 0) }
        on Napped
        on Dimmed
        on Glowed
        on(Burned) { |lamp, _| lamp.with(heat: 9) }
      end
    end

    class Make < Pinky::Operation
      creates Lamp
      emits Made

      def decide(_input) = [Made.new]
    end

    class Nap < Pinky::Operation
      changes Lamp
      emits Napped

      def decide(lamp, _input)
        NAPS << lamp
        [Napped.new]
      end
    end

    class Dim < Pinky::Operation
      changes Lamp
      emits Dimmed
      input { field :by, Integer, min: 1, max: 2 }

      requires("it dims by one", refusal: :too_much) { |_lamp, input| input.by == 1 }

      def decide(_lamp, _input) = [Dimmed.new]
    end

    class Glow < Pinky::Operation
      changes Lamp
      emits Glowed

      def decide(lamp, _input)
        GLOWS << lamp
        [Glowed.new]
      end
    end

    class Flash < Pinky::Flow
      part Glow
    end

    class Burn < Pinky::Operation
      changes Lamp
      emits Burned

      def decide(_lamp, _input) = [Burned.new]
    end
  end

  LAMPS = Pinky::Internal::Search.run(Lamps)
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

  def lamp = Lamps.const_get(:Lamp)

  def by_name(list) = list.sort_by { |one| one.to_s }

  # What the next four tests stand on: the search knew these calls without playing them again. Nap is tried on each
  # lamp from every state of the other, and its decide ran once: both lamps are in the same state. Flash is known by
  # its lamp's id too, so Glow's decide ran once for each lamp, and once more when the finding below was played again.
  def test_the_search_of_the_lamps_played_each_call_once
    assert_equal 12, LAMPS.states
    assert_equal [1, 3], [NAPS.size, GLOWS.size]
  end

  # A guard that refused counts, though the call it refused is known after its first time.
  def test_a_guard_that_refused_a_call_known_after_counts
    assert_equal [guard(Lamps::Dim)], LAMPS.coverage.refused
  end

  # Every status counts, and so does every line: Nap's too, which leaves the lamp as it was and so reaches no new
  # state (printfarm's case on #131).
  def test_a_status_and_a_line_count_when_the_call_reaches_no_new_state
    assert_equal [[lamp, :dim], [lamp, :lit], [lamp, :up]], by_name(LAMPS.coverage.statuses)
    assert_equal by_name(%i[Made Napped Dimmed Glowed].map { |event| Lamps.const_get(event) }),
                 by_name(LAMPS.coverage.moves.map { |_, move| move.event })
  end

  # A flow that was accepted counts, with its part, which is never called on its own.
  def test_a_flow_and_its_part_count_when_the_flow_is_known_after
    assert_equal by_name([Lamps::Make, Lamps::Nap, Lamps::Dim, Lamps::Flash, Lamps::Glow]), by_name(LAMPS.coverage.accepted)
  end

  # A rule broken beside another counts: the finding names the first, and the coverage both.
  def test_a_rule_broken_beside_another_counts
    violations = LAMPS.findings.select { |finding| finding.kind == :violation }

    assert_equal ["a lamp is never hot", "a lamp is never very hot"], LAMPS.coverage.broken.map(&:sentence)
    assert_equal ["a lamp is never hot"], violations.map { |finding| finding.rule.sentence }
  end

  # What the contract file records (#27, RFC 0016 "The ratchet"): Dim's guard refuses 2, which was tried all the same.
  # Glow is only a part, so its flow says what it was given, and an id is left out.
  def test_tried_are_the_values_that_each_call_was_given
    assert_equal({ by: [1, 2] }, LAMPS.coverage.tried.fetch(Lamps::Dim))
    assert_equal({}, LAMPS.coverage.tried.fetch(Lamps::Flash))
    refute_includes LAMPS.coverage.tried.keys, Lamps::Glow
  end

  # A search that stops while it plays a call's values hasn't tried them all, so it says none of them.
  def test_the_values_of_a_call_that_the_search_stopped_in_are_not_tried
    search = Pinky::Internal::Search
    stopped = search.run(Lamps, bounds: search::BOUNDS.with(states: 1)).coverage

    assert_empty stopped.tried
    assert_equal [Lamps::Make], search.run(Lamps, bounds: search::BOUNDS.with(states: 2)).coverage.tried.keys.first(1)
  end

  def test_two_searches_give_the_same_coverage
    assert_equal coverage, Pinky::Internal::Search.run(House).coverage
  end
end
