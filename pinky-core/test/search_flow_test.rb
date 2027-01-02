# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

# RFC 0004's ferry, boarding with a pass: a flow is one step of a run, and its parts are never steps (RFC 0007, #62).
class SearchFlowTest < Minitest::Test
  # Counts the transactions of the app's one store while it watches.
  module Touched
    class << self
      attr_accessor :on, :count
    end

    def transaction(...)
      Touched.count += 1 if Touched.on
      super
    end
  end
  Pinky::Internal::STORE.singleton_class.prepend(Touched)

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

    # The flow's rule sees a pass only through it (RFC 0004, "Between modules").
    class ShowPass < Pinky::Operation
      reads Pass
      answers :rides_left
    end
  end

  RIDES = proc { |before, after, _input| before.pass.rides_left - after.pass.rides_left == after.sailing.aboard - before.sailing.aboard }

  # Crossings with Board's guard and the flow's rule. Board is a part only: nobody boards without a pass. With `twice`,
  # BoardTwice is exposed instead of BoardWithPass.
  def self.crossings(guard, rule = RIDES, twice: false)
    Module.new do
      extend Pinky::BoundedContext
      exposes :schedule, twice ? :board_twice : :board_with_pass

      scheduled = const_set(:SailingScheduled, Class.new(Pinky::Event) { field :capacity, Integer })
      boarded = const_set(:PassengersBoarded, Class.new(Pinky::Event) { field :passengers, Integer })

      sailing = const_set :Sailing, Class.new(Pinky::Aggregate) {
        field :capacity, Integer
        field :aboard, Integer

        invariant("no more passengers are aboard than the ferry carries", refusal: :full) { |s| s.aboard <= s.capacity }

        evolve do
          creates(scheduled) { |event| new(capacity: event.capacity, aboard: 0) }
          on(boarded) { |s, event| s.with(aboard: s.aboard + event.passengers) }
        end

        def places_left = capacity - aboard
      }

      const_set :Schedule, Class.new(Pinky::Operation) {
        creates sailing
        emits scheduled
        input { field :capacity, Integer, min: 1, max: 2 }

        define_method(:decide) { |input| [scheduled.new(capacity: input.capacity)] }
      }
      board = const_set :Board, Class.new(Pinky::Operation) {
        changes sailing
        emits boarded
        input { field :passengers, Integer, min: 1 }

        requires("everyone boarding has a place", refusal: :full, &guard)

        define_method(:decide) { |_sailing, input| [boarded.new(passengers: input.passengers)] }
      }
      const_set :BoardWithPass, Class.new(Pinky::Flow) {
        part Passes::UseRides, rides: :passengers
        part board

        ensures("every passenger who boards uses one ride", &rule)
      }
      # The second group is judged with the sailing as the first one left it.
      const_set :BoardTwice, Class.new(Pinky::Flow) {
        part board, passengers: :first
        part board, passengers: :second
      }
    end
  end

  AS_WRITTEN = crossings(proc { |s, input| input.passengers <= s.places_left })
  TOO_WEAK = crossings(proc { |s, input| input.passengers <= s.capacity })
  TOO_STRICT = crossings(proc { |s, input| input.passengers < s.places_left })
  CLOSED = crossings(proc { false })
  RULE_BROKEN = crossings(proc { |s, input| input.passengers <= s.places_left },
                          proc { |before, after, _input| after.pass.rides_left == before.pass.rides_left })
  ONLY_EMPTY = crossings(proc { |s, input| s.aboard.zero? && input.passengers <= s.places_left }, twice: true)

  # Each search runs once: the tests read its result.
  RESULTS = Hash.new { |results, crossings| results[crossings] = Pinky::Internal::Search.run(Passes, crossings) }

  def search(crossings) = RESULTS[crossings]

  # Each step of a finding's run, in words: what it calls, and its input without ids.
  def steps(finding)
    finding.run.steps.map do |step|
      [Pinky::Internal::Names.snake(step.operation.name.split("::").last), *step.values.values.grep_v(Pinky::Id)]
    end
  end

  def test_the_right_guards_find_nothing_within_the_bounds
    result = search(AS_WRITTEN)

    assert_empty result.findings
    assert result.exhausted
    assert_operator result.states, :>, 10
  end

  # Issue a pass of 2 rides and schedule a sailing for 1: the first boarding fills it, and the second overloads it.
  def test_a_loosened_board_is_found_by_the_shortest_run_of_calls_and_flows
    finding, *others = search(TOO_WEAK).findings

    assert_empty others
    assert_equal :violation, finding.kind
    assert_equal [[:issue, 2], [:schedule, 1], [:board_with_pass, 1], [:board_with_pass, 1]], steps(finding)
    assert_match(/Board broke the rule "no more passengers are aboard than the ferry carries".\nNext: /, finding.message)
    assert_equal %i[accepted accepted accepted violation], finding.run.replay.map(&:verdict)
  end

  # A flow is one step: its parts are never steps of the run, and a run counts them as one.
  def test_a_flow_call_is_one_step
    run = search(TOO_WEAK).findings.first.run

    assert_equal 4, run.size
    assert_equal [TOO_WEAK.const_get(:BoardWithPass)] * 2, run.steps.last(2).map(&:operation)
    assert_equal %i[pass_id passengers sailing_id], run.steps.last.values.keys
  end

  # Board always refuses, so the flow never changes the state: a refused Board gives back the rides that UseRides took,
  # and the states are those of issuing and scheduling alone.
  def test_a_refused_board_gives_the_rides_back
    result = search(CLOSED)
    alone = Pinky::Internal::Search.new([Passes::Issue, CLOSED.const_get(:Schedule)], [], Pinky::Internal::Search::BOUNDS).run

    assert_equal alone.states, result.states
    assert_equal [:unjustified_refusal], result.findings.map(&:kind)
  end

  def test_a_flows_broken_ensures_is_a_violation
    finding, *others = search(RULE_BROKEN).findings

    assert_empty others
    assert_equal :violation, finding.kind
    assert_equal [[:issue, 1], [:schedule, 1], [:board_with_pass, 1]], steps(finding)
    assert_match(/BoardWithPass broke the rule "every passenger who boards uses one ride"\.\nNext: /, finding.message)
    assert_equal %i[accepted accepted violation], finding.run.replay.map(&:verdict)
  end

  def test_an_unjustified_refusal_inside_a_flow_names_its_part
    finding, *others = search(TOO_STRICT).findings

    assert_empty others
    assert_equal :unjustified_refusal, finding.kind
    assert_equal [[:issue, 1], [:schedule, 1], [:board_with_pass, 1]], steps(finding)
    assert_match(/\Arefused with :full \(in Board: needs: everyone boarding has a place\), but .*\nNext: /, finding.message)
    assert_equal %i[accepted accepted refused], finding.run.replay.map(&:verdict)
  end

  # Only an empty ferry boards, so the second group is refused, judged with the sailing as the first one left it. With 1
  # place, boarding it would overload the ferry, so the refusal is justified. With 2, it is not. Judged with the state
  # before the flow, the sailing for 1 would come first, and look unjustified.
  def test_a_refusal_is_judged_with_the_state_the_flow_reached
    finding, *others = search(ONLY_EMPTY).findings

    assert_empty others
    assert_equal [[:schedule, 2], [:board_twice, 1, 1]], steps(finding)
    assert_match(/\Arefused with :full \(in Board: /, finding.message)
  end

  # A counter whose evolve fails on its second count, which only a flow that counts twice reaches.
  module Counting
    extend Pinky::BoundedContext
    exposes :start, :count_twice
    exposes :count, to: :flows

    class Started < Pinky::Event; end
    class Counted < Pinky::Event; end

    class Counter < Pinky::Aggregate
      field :total, Integer

      evolve do
        creates(Started) { |_| new(total: 0) }
        on(Counted) do |counter, _|
          raise "can't count past 1" if counter.total == 1

          counter.with(total: counter.total + 1)
        end
      end
    end

    class Start < Pinky::Operation
      creates Counter
      emits Started

      def decide(_input) = [Started.new]
    end

    class Count < Pinky::Operation
      changes Counter
      emits Counted

      def decide(_counter, _input) = [Counted.new]
    end

    class CountTwice < Pinky::Flow
      part Count
      part Count
    end
  end

  def test_a_part_that_raises_is_an_error_of_its_flow
    finding, *others = Pinky::Internal::Search.run(Counting).findings

    assert_empty others
    assert_equal [:error, [[:start], [:count_twice]]], [finding.kind, steps(finding)]
    assert_match(/\A#{Counting::CountTwice} raised RuntimeError: can't count past 1\.\nIt was raised in \S+::Count, part 2 of \S+::CountTwice\.\nNext: correct the code, /, finding.message)
    assert_equal %i[accepted error], finding.run.replay.map(&:verdict)
  end

  # Every flow step from a state is played on one scratch store (#77). A step that appends and is then refused, raises
  # or is accepted must leave the store as it was seeded. The search plays the flows in the order it is given them: if
  # CountThenRefuse or CountThenRaise kept the Counted of its first part, CountOnce would see a total of 1 right after
  # Start, and break the rule one step early. If CountOnce kept its own, CountOnceMore would.
  module Leaking
    extend Pinky::BoundedContext
    exposes :start
    exposes :count, :refuse, :raise_up, to: :flows

    class Started < Pinky::Event; end
    class Counted < Pinky::Event; end

    class Counter < Pinky::Aggregate
      field :total, Integer

      invariant("a counter counts to 1 at most") { |counter| counter.total <= 1 }

      evolve do
        creates(Started) { |_| new(total: 0) }
        on(Counted) { |counter, _| counter.with(total: counter.total + 1) }
      end
    end

    class Start < Pinky::Operation
      creates Counter
      emits Started

      def decide(_input) = [Started.new]
    end

    class Count < Pinky::Operation
      changes Counter
      emits Counted

      def decide(_counter, _input) = [Counted.new]
    end

    class Refuse < Pinky::Operation
      changes Counter
      emits Counted

      requires("never", refusal: :closed) { |_counter, _input| false }

      def decide(_counter, _input) = [Counted.new]
    end

    class RaiseUp < Pinky::Operation
      changes Counter
      emits Counted

      def decide(_counter, _input) = raise("up")
    end

    class CountThenRefuse < Pinky::Flow
      part Count
      part Refuse
    end

    class CountThenRaise < Pinky::Flow
      part Count
      part RaiseUp
    end

    class CountOnce < Pinky::Flow
      part Count
    end

    class CountOnceMore < Pinky::Flow
      part Count
    end
  end

  def test_no_flow_step_sees_what_another_from_the_same_state_appended
    flows = %i[CountThenRefuse CountThenRaise CountOnce CountOnceMore].map { |name| Leaking.const_get(name) }
    findings = Pinky::Internal::Search.new([Leaking.const_get(:Start)], flows, Pinky::Internal::Search::BOUNDS).run.findings
    expected = [
      [:unjustified_refusal, [[:start], [:count_then_refuse]]],
      [:error, [[:start], [:count_then_raise]]],
      [:violation, [[:start], [:count_once], [:count_then_refuse]]],
      [:violation, [[:start], [:count_once], [:count_then_raise]]],
      [:violation, [[:start], [:count_once], [:count_once]]],
      [:violation, [[:start], [:count_once], [:count_once_more]]]
    ]

    assert_equal expected, findings.map { |finding| [finding.kind, steps(finding)] }
    assert_equal [%i[refused], %i[error], *[%i[accepted violation]] * 4], findings.map { |finding| finding.run.replay.map(&:verdict).drop(1) }
  end

  # A tag whose event can't be built again from its fields, which the search does when it seeds a flow's store with an
  # event that names an aggregate (#77). Seeding is part of the flow step, so the step is a finding and the search goes on.
  module Unseedable
    extend Pinky::BoundedContext
    exposes :start, :tag, :touch

    class Started < Pinky::Event; end

    class Tagged < Pinky::Event
      field :other_id, Pinky::Id

      def to_h = super.merge(label: "x")
    end

    class Counter < Pinky::Aggregate
      field :tags, Integer

      evolve do
        creates(Started) { |_| new(tags: 0) }
        on(Tagged) { |counter, _| counter.with(tags: counter.tags + 1) }
      end
    end

    class Start < Pinky::Operation
      creates Counter
      emits Started

      def decide(_input) = [Started.new]
    end

    class Tag < Pinky::Operation
      changes Counter
      emits Tagged

      input { field :other_id, Pinky::Id }

      def decide(_counter, input) = [Tagged.new(other_id: input.other_id)]
    end

    class Look < Pinky::Operation
      reads Counter
      answers :tags
    end

    class Touch < Pinky::Flow
      part Look
    end
  end

  def test_a_store_that_cant_be_seeded_is_a_finding_of_the_flow_step
    result = Pinky::Internal::Search.run(Unseedable)

    assert result.exhausted
    assert_includes result.findings.map { |finding| steps(finding).first(3) }, [[:start], [:tag], [:touch]]
  end

  def test_a_flow_step_leaves_current_store_untouched
    Touched.on = true
    Touched.count = 0
    Pinky::Internal::Search.run(Passes, AS_WRITTEN)

    assert_equal 0, Touched.count
  ensure
    Touched.on = false
  end

  def test_two_searches_give_the_same_result
    assert_equal search(TOO_WEAK), Pinky::Internal::Search.run(Passes, TOO_WEAK)
    assert_equal search(TOO_STRICT), Pinky::Internal::Search.run(Passes, TOO_STRICT)
  end
end
