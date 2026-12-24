# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

# The sailing of RFC 0004, which boards until it departs.
class MachineTest < Minitest::Test
  include Misdeclared

  class SailingScheduled < Pinky::Event
    field :capacity, Integer
  end

  class PassengersBoarded < Pinky::Event
    field :passengers, Integer
  end

  class SailingDeparted < Pinky::Event
  end

  class SailingDelayed < Pinky::Event
  end

  class Sailing < Pinky::Aggregate
    field :capacity, Integer
    field :aboard, Integer

    machine :status, refusal: :not_boarding, next: "Take the next ferry." do
      on SailingScheduled, to: :boarding
      on PassengersBoarded, from: :boarding
      on SailingDelayed, from: :boarding, to: :held_up
      on SailingDeparted, from: :boarding, to: :departed
      on SailingDeparted, from: :held_up, to: :departed_late
    end

    evolve do
      creates(SailingScheduled) { |event| new(capacity: event.capacity, aboard: 0) }
      on(PassengersBoarded) { |sailing, event| new(capacity: sailing.capacity, aboard: sailing.aboard + event.passengers) }
      on SailingDelayed
      on SailingDeparted
    end
  end

  class Schedule < Pinky::Operation
    creates Sailing
    emits SailingScheduled
    input { field :capacity, Integer }

    def decide(input) = [SailingScheduled.new(capacity: input.capacity)]
  end

  class Board < Pinky::Operation
    changes Sailing
    emits PassengersBoarded
    input { field :passengers, Integer, min: 1 }
    requires("everyone has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.capacity }
    requires("no crowds", refusal: :not_boarding) { |_, input| input.passengers < 10 }

    def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers)]
  end

  class Depart < Pinky::Operation
    changes Sailing
    emits SailingDeparted

    def decide(_sailing, _input) = [SailingDeparted.new]
  end

  class Delay < Pinky::Operation
    changes Sailing
    emits SailingDelayed

    def decide(_sailing, _input) = [SailingDelayed.new]
  end

  class DepartThenBoard < Pinky::Operation
    changes Sailing
    emits SailingDeparted, PassengersBoarded

    def decide(_sailing, _input) = [SailingDeparted.new, PassengersBoarded.new(passengers: 1)]
  end

  class ShowSailing < Pinky::Operation
    reads Sailing
    answers :status, :aboard
  end

  def setup = @store = Pinky::Internal::StandIn.new

  def call(operation, **values) = Pinky::Internal.call(operation, values, store: @store)
  def scheduled(capacity = 20) = call(Schedule, capacity:).value.fetch(:sailing_id)
  def show(id) = call(ShowSailing, sailing_id: id).value
  def fold(*events) = Sailing.evolve.fold([SailingScheduled.new(capacity: 5), *events])

  def test_each_event_leads_to_its_status
    id = scheduled
    assert_equal({ status: :boarding, aboard: 0 }, show(id))

    call(Board, sailing_id: id, passengers: 3)
    assert_equal({ status: :boarding, aboard: 3 }, show(id))

    call(Depart, sailing_id: id)
    assert_equal({ status: :departed, aboard: 3 }, show(id))
  end

  def test_an_event_leads_to_one_status_from_each_status
    id = scheduled
    call(Delay, sailing_id: id)
    call(Depart, sailing_id: id)

    assert_equal :departed_late, show(id)[:status]
  end

  def test_the_wrong_status_is_refused_with_the_machine_s_code
    id = scheduled
    call(Delay, sailing_id: id)
    refusal = call(Board, sailing_id: id, passengers: 1).refusal

    assert_equal [:not_boarding, "the sailing is held up", "Take the next ferry."], refusal.deconstruct
    assert_equal 0, show(id)[:aboard]
  end

  # RFC 0004: its input, whether the aggregate exists, its status, then its guards as written.
  def test_the_status_is_judged_before_the_guards_and_after_the_input
    id = scheduled
    call(Depart, sailing_id: id)

    assert_equal :invalid_input, call(Board, sailing_id: id, passengers: 0).refusal.code
    assert_equal :not_boarding, call(Board, sailing_id: id, passengers: 99).refusal.code
    assert_equal :full, call(Board, sailing_id: scheduled, passengers: 99).refusal.code
  end

  def test_a_guard_with_the_machine_s_code_takes_its_next_step
    assert_equal ["no crowds", "Take the next ferry."],
                 call(Board, sailing_id: scheduled, passengers: 12).refusal.then { |r| [r.message, r.next] }
  end

  def test_an_operation_is_refused_only_if_none_of_its_events_may_happen
    either = Class.new(Pinky::Operation) do
      changes Sailing
      emits PassengersBoarded, SailingDeparted
      def decide(sailing, _) = [sailing.status == :boarding ? PassengersBoarded.new(passengers: 1) : SailingDeparted.new]
    end
    id = scheduled
    call(Delay, sailing_id: id)

    assert_predicate call(either, sailing_id: id), :ok?
    refute_predicate call(either, sailing_id: id), :ok?
  end

  def test_a_move_the_machine_does_not_allow_is_a_violation
    id = scheduled
    error = assert_raises(Pinky::Violation) { call(DepartThenBoard, sailing_id: id) }

    assert_match(/PassengersBoarded while the sailing is departed.*^Next: /m, error.message)
    assert_equal({ status: :boarding, aboard: 0 }, show(id))
  end

  def test_a_replay_never_refuses_a_move
    state = fold(SailingDeparted.new, PassengersBoarded.new(passengers: 1))

    assert_equal [:departed, 1], [state.status, state.aboard]
  end

  def test_the_status_is_part_of_the_state
    boarding, departed = fold, fold(SailingDeparted.new)

    refute_equal boarding, departed
    refute_equal boarding.hash, departed.hash
    assert_equal departed, fold(SailingDeparted.new)
    assert_equal({ capacity: 5, aboard: 0, status: :departed }, departed.to_h)
    assert_match(/status: :departed/, departed.inspect)
    assert_predicate departed, :frozen?
  end

  def test_only_the_machine_writes_the_status
    assert_equal :departed, fold(SailingDeparted.new).with(aboard: 1).status
    assert_raises(Pinky::Violation) { fold.with(status: :departed) }
    assert_raises(Pinky::Violation) { Sailing.new(capacity: 1, aboard: 0, status: :departed) }
  end

  def test_the_machine_is_plain_data
    machine = Sailing.machine

    assert_equal %i[boarding held_up departed departed_late], machine.statuses
    assert_equal [SailingDelayed, :boarding, :held_up], machine.moves[2].deconstruct
    assert_equal [:status, :not_boarding, "Take the next ferry.", nil, nil],
                 [machine.name, machine.refusal, machine.next, machine.accept, machine.because]
  end

  def aggregate(&) = Class.new(Pinky::Aggregate) { field :capacity, Integer }.tap { |kind| kind.class_eval(&) }

  def misdeclared(words, **options, &)
    options = { refusal: :no, **options }
    assert_match(words, assert_misdeclared { aggregate { machine(:status, **options, &) } }.message)
  end

  def test_a_line_that_can_not_be_right_is_refused
    misdeclared(/under Pinky::Event/) { on :departed, from: :boarding }
    misdeclared(/neither from: nor to:/) { on SailingDeparted }
    misdeclared(/a status is a Symbol/) { on SailingDeparted, from: %i[boarding held_up] }
    misdeclared(/two lines from boarding/) { 2.times { on SailingDeparted, from: :boarding, to: :departed } }
    misdeclared(/no refusal:/, refusal: nil) { nil }
    misdeclared(/Pinky's own code/, refusal: :not_found) { nil }
    misdeclared(/accept: is one of/, accept: :hoped) { nil }
  end

  def test_an_aggregate_has_one_machine_that_owns_its_status
    assert_misdeclared { aggregate { 2.times { machine(:status, refusal: :no) { nil } } } }
    assert_misdeclared { aggregate { machine(:capacity, refusal: :no) { nil } } }
    assert_misdeclared { aggregate { machine(:status, refusal: :no) { nil }; field :status, String } }
    assert_misdeclared { aggregate { machine(:status, refusal: :no) } }
    assert_misdeclared { aggregate { machine("status", refusal: :no) { nil } } }
  end

  # The two tables may come in any order, so they are compared once an operation is used.
  def misfit(words, &moves)
    kind = aggregate do
      machine(:status, refusal: :no, &moves)
      evolve { creates(SailingScheduled) { |_| new(capacity: 1) }; on SailingDeparted }
    end
    show = Class.new(Pinky::Operation) { reads kind; answers :status }
    assert_match(words, assert_misdeclared { Pinky::Internal::Declaration.check(show) }.message)
  end

  def test_the_machine_and_evolve_agree
    misfit(/machine has no line for/) { on SailingScheduled, to: :boarding }
    misfit(/evolve has no line for/) do
      on SailingScheduled, to: :boarding
      on SailingDeparted, from: :boarding
      on SailingDelayed, from: :boarding
    end
    misfit(/remove from:/) { on SailingScheduled, from: :boarding; on SailingDeparted, from: :boarding }
    misfit(/no from:/) { on SailingScheduled, to: :boarding; on SailingDeparted, to: :departed }
    misfit(/never bording/) { on SailingScheduled, to: :boarding; on SailingDeparted, from: :bording }
  end
end
