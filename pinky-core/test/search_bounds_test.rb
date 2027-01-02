# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

# RFC 0012: the defaults, the integers a field is given, the modules searched together, and a search that stops.
class SearchBoundsTest < Minitest::Test
  Search = Pinky::Internal::Search

  # RFC 0012's print farm: a printer has at most one active job, and the guard forgets that `copies` can be more than 1.
  module PrintFarm
    extend Pinky::BoundedContext
    exposes :install, :queue

    class PrinterInstalled < Pinky::Event; end

    class JobQueued < Pinky::Event
      field :copies, Integer
    end

    class Printer < Pinky::Aggregate
      field :active, Integer

      invariant("a printer has at most one active job", refusal: :busy) { |printer| printer.active <= 1 }

      evolve do
        creates(PrinterInstalled) { |_event| new(active: 0) }
        on(JobQueued) { |printer, event| printer.with(active: printer.active + event.copies) }
      end
    end

    class Install < Pinky::Operation
      creates Printer
      emits PrinterInstalled

      def decide(_input) = [PrinterInstalled.new]
    end

    class Queue < Pinky::Operation
      changes Printer
      emits JobQueued
      input { field :copies, Integer, min: 0 }

      requires("the printer is idle", refusal: :busy) { |printer, _input| printer.active.zero? }

      def decide(_printer, input) = [JobQueued.new(copies: input.copies)]
    end
  end

  # RFC 0012's ferry company: only the flow in Crossings uses Passes::UseRides. Depot keeps the id of a pass, and no flow
  # joins it to Passes.
  module Passes
    extend Pinky::BoundedContext
    exposes :issue
    exposes :use_rides, to: :flows

    class PassIssued < Pinky::Event
      field :rides, Integer
    end

    class RidesUsed < Pinky::Event
      field :rides, Integer
    end

    class Pass < Pinky::Aggregate
      field :rides_left, Integer

      evolve do
        creates(PassIssued) { |event| new(rides_left: event.rides) }
        on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
      end
    end

    class Issue < Pinky::Operation
      creates Pass
      emits PassIssued
      input { field :rides, Integer, min: 1, max: 2 }

      def decide(input) = [PassIssued.new(rides: input.rides)]
    end

    class UseRides < Pinky::Operation
      changes Pass
      emits RidesUsed
      input { field :rides, Integer, min: 1 }

      requires("the pass has enough rides", refusal: :not_enough_rides) { |pass, input| input.rides <= pass.rides_left }

      def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
    end
  end

  module Crossings
    extend Pinky::BoundedContext
    exposes :schedule, :board_with_pass
    exposes :board, to: :flows

    class SailingScheduled < Pinky::Event; end
    class PassengersBoarded < Pinky::Event; end

    class Sailing < Pinky::Aggregate
      field :boardings, Integer

      evolve do
        creates(SailingScheduled) { |_event| new(boardings: 0) }
        on(PassengersBoarded) { |sailing, _event| sailing.with(boardings: sailing.boardings + 1) }
      end
    end

    class Schedule < Pinky::Operation
      creates Sailing
      emits SailingScheduled

      def decide(_input) = [SailingScheduled.new]
    end

    class Board < Pinky::Operation
      changes Sailing
      emits PassengersBoarded

      def decide(_sailing, _input) = [PassengersBoarded.new]
    end

    class BoardWithPass < Pinky::Flow
      part Passes::UseRides
      part Board
    end
  end

  module Depot
    extend Pinky::BoundedContext
    exposes :store

    class PassStored < Pinky::Event
      field :pass_id, Pinky::Id
    end

    class Shelf < Pinky::Aggregate
      field :pass_id, Pinky::Id

      evolve { creates(PassStored) { |event| new(pass_id: event.pass_id) } }
    end

    class Store < Pinky::Operation
      creates Shelf
      emits PassStored
      input { field :pass_id, Pinky::Id }

      def decide(input) = [PassStored.new(pass_id: input.pass_id)]
    end
  end

  # A third module, linked to Passes only through Crossings.
  module Tours
    extend Pinky::BoundedContext
    exposes :tour

    class Tour < Pinky::Flow
      part Crossings::Board
    end
  end

  def integers(bounds: Search::BOUNDS, **limits)
    bounds.tries(Pinky::Internal::Field.declare(:number, Integer, **limits))
  end

  def result(steps:, states:, covered:, per_kind: 2, values: :field_limits_and_samples)
    bounds = Search::BOUNDS.with(steps:, per_kind:, states:, values:)
    Search::Result.new(findings: [], bounds:, states:, exhausted: covered == steps, steps_covered: covered,
                       accepted: Set[], coverage: Search::Recorder.new.coverage)
  end

  def test_the_defaults_are_5_steps_2_per_kind_and_200_000_states
    bounds = Search::BOUNDS

    assert_equal [5, 2, 200_000], [bounds.steps, bounds.per_kind, bounds.states]
    assert_equal bounds, Search.run(PrintFarm).bounds
  end

  # The table of RFC 0012, "The values it tries".
  def test_the_integers_are_the_small_ones_and_those_at_the_limits_within_the_limits
    assert_equal [1, 2, 999, 1000], integers(min: 1, max: 1000)
    assert_equal [0, 1, 2, 99, 100], integers(min: 0, max: 100)
    assert_equal [-5, -4, -1, 0, 1, 2, 4, 5], integers(min: -5, max: 5)
    assert_equal [0, 1, 2], integers(min: 0)
    assert_equal [1, 2], integers(min: 1)
    assert_equal [-1, 0, 1, 2], integers
  end

  def test_zero_is_tried_when_it_is_in_range_and_no_value_past_a_limit_is
    assert_equal [-1000, -999, -1, 0, 1, 2, 999, 1000], integers(min: -1000, max: 1000)
    assert_equal [-9, -8, -4, -3], integers(min: -9, max: -3)
    assert_equal [50, 51, 59, 60], integers(min: 50, max: 60)
    assert_equal [-1, 0, 1, 2, 9, 10], integers(max: 10)
    assert_equal [7], integers(min: 7, max: 7)
    assert_equal [1, 2], integers(min: 1, max: 2)
  end

  # The table of RFC 0017, "What is tried": only a field with both limits is given fewer.
  def test_with_field_limits_a_field_with_both_is_given_those_two_only
    bounds = FIELD_LIMITS

    assert_equal [1, 1000], integers(bounds:, min: 1, max: 1000)
    assert_equal [-5, 5], integers(bounds:, min: -5, max: 5)
    assert_equal [7], integers(bounds:, min: 7, max: 7)
    [{ min: 0 }, { min: 1 }, { max: 10 }, {}].each { |limits| assert_equal integers(**limits), integers(bounds:, **limits) }
  end
  FIELD_LIMITS = Search::BOUNDS.with(values: :field_limits)

  # RFC 0017's shop: the reserve guard compares the order with all the units, not with those still free. An item is
  # stocked with 0 or the most it can hold, so with field limits only, the oversell first needs a restock of 1.
  module Shop
    extend Pinky::BoundedContext
    exposes :stock, :restock, :reserve

    class Stocked < Pinky::Event
      field :units, Integer
    end

    class Restocked < Pinky::Event
      field :units, Integer
    end

    class Reserved < Pinky::Event
      field :units, Integer
    end

    class Item < Pinky::Aggregate
      field :on_hand, Integer, min: 0
      field :reserved, Integer, min: 0

      invariant("no more units are reserved than are on hand", refusal: :out_of_stock) { |item| item.reserved <= item.on_hand }

      evolve do
        creates(Stocked) { |event| new(on_hand: event.units, reserved: 0) }
        on(Restocked) { |item, event| item.with(on_hand: item.on_hand + event.units) }
        on(Reserved) { |item, event| item.with(reserved: item.reserved + event.units) }
      end
    end

    class Stock < Pinky::Operation
      creates Item
      emits Stocked
      input { field :units, Integer, min: 0, max: 1000 }
      def decide(input) = [Stocked.new(units: input.units)]
    end

    class Restock < Pinky::Operation
      changes Item
      emits Restocked
      input { field :units, Integer, min: 1, max: 1000 }
      def decide(_item, input) = [Restocked.new(units: input.units)]
    end

    class Reserve < Pinky::Operation
      changes Item
      emits Reserved
      input { field :units, Integer, min: 1, max: 5 }
      requires("enough units are free", refusal: :out_of_stock, next: "Order less.") { |item, input| input.units <= item.on_hand }
      def decide(_item, input) = [Reserved.new(units: input.units)]
    end
  end

  def test_field_limits_can_miss_a_bug_that_samples_find_until_one_more_step_builds_the_value
    oversell = lambda do |**bounds|
      result = Search.run(Shop, bounds: Search::BOUNDS.with(per_kind: 1, **bounds))
      assert result.exhausted
      result.findings.find { |finding| finding.kind == :violation }&.run&.steps&.map { |step| step.values[:units] }
    end

    assert_equal [1, 1, 1], oversell.call(steps: 3)
    assert_nil oversell.call(steps: 3, values: :field_limits)
    assert_equal [0, 1, 1, 1], oversell.call(steps: 4, values: :field_limits)
  end

  # The limit and its neighbour alone, 0 and 1, miss it: two is the first number that a guard written for one gets wrong.
  def test_the_union_finds_the_print_farm_s_overload
    overload = Search.run(PrintFarm).findings.find { |finding| finding.kind == :violation }

    assert_equal [nil, 2], overload.run.steps.map { |step| step.values[:copies] }
    assert_match(/broke the rule "a printer has at most one active job"/, overload.message)

    without_two = Search.run(PrintFarm, bounds: Search::BOUNDS.with(integers: [0, 1]))
    refute_includes without_two.findings.map(&:kind), :violation
    assert without_two.exhausted
  end

  # A module with four operations and four flows, exposed in the order of `names`. Each flow has its own states to reach.
  def self.in_order(names)
    Module.new do
      made = const_set(:Made, Class.new(Pinky::Event) { field :size, Integer })
      thing = const_set(:Thing, Class.new(Pinky::Aggregate) { field :size, Integer; evolve { creates(made) { |event| new(size: event.size) } } })
      %w[Gift Award Grant Prize].each_with_index do |name, at|
        make = const_set(:"Make#{name}", Class.new(Pinky::Operation) {
          creates thing
          emits made
          define_method(:decide) { |_input| [made.new(size: at)] }
        })
        const_set(name, Class.new(Pinky::Flow) { part make })
      end
      extend Pinky::BoundedContext
      exposes(*names)
    end
  end

  CALLS = %i[make_gift gift make_award award make_grant grant make_prize prize].freeze
  FLOWS = CALLS.grep_v(/make_/).freeze
  # Each is a constant, since a flow finds its parts' module by name.
  ORDERS = [CALLS, CALLS.reverse, CALLS.rotate(3), FLOWS, FLOWS.reverse].each_with_index.to_h { |names, at| [const_set("InOrder#{at}", in_order(names)), names] }.freeze

  # Ruby lists constants in another order on each version, and a search that stops early would then reach other states and
  # give other levels (#238). One Ruby has one order, so the same calls exposed the other way round have to be made that
  # way round.
  def test_the_calls_are_made_in_the_order_the_module_exposes_them
    ORDERS.each do |mod, names|
      made = Search.run(mod, bounds: Search::BOUNDS.with(steps: 1)).coverage.tried.keys.map { |called| Pinky::Internal::Names.snake(called.name.split("::").last) }

      # The operations come first, and then the flows.
      assert_equal names.partition { |name| name.start_with?("make_") }.flatten, made
    end
  end

  # A module may be extended once its constants are there.
  def test_the_constants_that_a_module_had_before_it_was_one_are_in_one_order
    mod = Module.new
    %i[Prize Gift Award Grant].each { |name| mod.const_set(name, Module.new) }
    mod.extend(Pinky::BoundedContext)

    assert_equal %i[Award Gift Grant Prize], mod.__send__(:_inside)
  end

  def test_which_flow_a_stopped_search_reaches_follows_that_order
    ORDERS.select { |_, names| names.size == FLOWS.size }.each do |mod, names|
      stopped = Search.run(mod, bounds: Search::BOUNDS.with(states: 2))

      refute stopped.exhausted
      assert_equal names.first(2), stopped.accepted.map { |flow| Pinky::Internal::Names.snake(flow.name.split("::").last) }
    end
  end

  def test_a_module_is_searched_with_the_modules_its_flows_link_it_to
    assert_equal [[Passes, Crossings], [Depot]], Search.linked([Passes, Crossings, Depot])
    assert_equal [[Depot], [Crossings, Passes]], Search.linked([Depot, Crossings, Passes])
  end

  def test_modules_are_linked_through_others
    assert_equal [[Passes, Tours, Crossings], [Depot]], Search.linked([Passes, Depot, Tours, Crossings])
  end

  # Ruby's own flatten would make that call, to look inside the module (#310).
  def test_a_linked_module_may_expose_a_call_named_to_ary
    Tours.define_singleton_method(:to_ary) { raise "Pinky called to_ary" }
    assert_equal [[Passes, Tours, Crossings], [Depot]], Search.linked([Passes, Depot, Tours, Crossings])
  ensure
    Tours.singleton_class.remove_method(:to_ary)
  end

  # Depot keeps the id of a pass, and is searched alone.
  def test_an_id_field_alone_is_not_a_link
    assert_equal [[Passes], [Depot]], Search.linked([Passes, Depot])
  end

  def test_a_flow_whose_part_is_of_a_module_not_given_links_nothing
    assert_equal [[Crossings], [Depot]], Search.linked([Crossings, Depot])
  end

  def test_an_exhausted_search_covers_its_steps_and_says_nothing_of_stopping
    result = Search.run(Passes, Crossings, bounds: Search::BOUNDS.with(steps: 3))

    assert result.exhausted
    assert_equal 3, result.steps_covered
    assert_nil result.stopped_early
  end

  # The steps covered are the last level completed: with the cap at the states of 2 steps and one more, the third level is
  # started and not finished.
  def test_a_stopped_search_gives_the_steps_it_covered
    two_steps = Search.run(Passes, Crossings, bounds: Search::BOUNDS.with(steps: 2))
    assert two_steps.exhausted

    result = Search.run(Passes, Crossings, bounds: Search::BOUNDS.with(states: two_steps.states + 1))

    refute result.exhausted
    assert_equal two_steps.states + 1, result.states
    assert_equal 2, result.steps_covered
    assert_match(/\Astopped early: at #{result.states} states, before the search was finished\n/, result.stopped_early)
    assert_includes result.stopped_early, "Every state reachable in up to 2 steps was checked"
  end

  def test_a_search_that_reaches_its_cap_exactly_and_finds_nothing_more_is_exhausted
    whole = Search.run(Passes, Crossings, bounds: Search::BOUNDS.with(steps: 2))
    result = Search.run(Passes, Crossings, bounds: Search::BOUNDS.with(steps: 2, states: whole.states))

    assert result.exhausted
    assert_equal 2, result.steps_covered
  end

  # The example of RFC 0012, "A search that stops".
  def test_a_stopped_search_says_so_on_lines_of_its_own
    assert_equal <<~TEXT.chomp, result(steps: 6, states: 200_000, covered: 5).stopped_early
      stopped early: at 200,000 states, before the search was finished
        Every state reachable in up to 5 steps was checked, with at most 2 aggregates of each kind. Some of 6 steps were too.
        Next: to look further, raise states: in pinky.yml.
              If 5 steps are enough for this module, set steps: to 5, to claim only what was covered. The search then finishes.
    TEXT
  end

  # RFC 0017, "The level says it": after the count of aggregates.
  def test_a_stopped_search_with_field_limits_says_so
    text = result(steps: 6, states: 200_000, covered: 5, values: :field_limits).stopped_early

    assert_includes text, "was checked, with at most 2 aggregates of each kind and each input with two limits tried at those limits only. Some of"
  end

  def test_a_stopped_search_never_says_exhausted_and_counts_one_step_as_one
    text = result(steps: 5, states: 1_234_567, covered: 1, per_kind: 1).stopped_early

    refute_match(/exhausted/, text)
    assert_includes text, "at 1,234,567 states"
    assert_includes text, "in up to 1 step was checked, with at most 1 aggregate of each kind. Some of 2 steps were too."
    assert_includes text, "If 1 step is enough for this module, set steps: to 1,"
  end

  # steps: is at least 1, so there is nothing lower to claim.
  def test_a_search_that_stops_within_its_first_step_does_not_say_to_lower_steps
    text = result(steps: 5, states: 50, covered: 0).stopped_early

    assert_match(/\Astopped early: at 50 states, before the search was finished\n  No step was covered: /, text)
    assert_match(/\n  Next: to look further, raise states: in pinky.yml\.\z/, text)
  end
end
