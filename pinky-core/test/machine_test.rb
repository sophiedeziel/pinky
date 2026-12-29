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

  def setup = @store = Pinky::Internal::MemoryStore.new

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

    assert_equal [:not_boarding, "needs: the sailing is boarding (it is held up)", "Take the next ferry."], refusal.deconstruct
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
    assert_equal ["needs: no crowds", "Take the next ferry."],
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

  def test_the_message_names_every_status_that_would_do
    id = scheduled
    call(Delay, sailing_id: id)
    call(Depart, sailing_id: id)

    assert_equal "needs: the sailing is boarding or held up (it is departed late)", call(Depart, sailing_id: id).refusal.message
  end

  def test_a_move_the_machine_does_not_allow_is_a_violation
    id = scheduled
    error = assert_raises(Pinky::Violation) { call(DepartThenBoard, sailing_id: id) }

    assert_match(/PassengersBoarded while the sailing is departed.*^Next: /m, error.message)
    assert_equal({ status: :boarding, aboard: 0 }, show(id))
  end

  def test_an_event_decided_before_the_creation_is_a_violation
    too_early = Class.new(Pinky::Operation) do
      creates Sailing
      emits SailingScheduled, PassengersBoarded
      def decide(_) = [PassengersBoarded.new(passengers: 1), SailingScheduled.new(capacity: 1)]
    end

    error = assert_raises(Pinky::Violation) { call(too_early) }
    assert_match(/PassengersBoarded while the sailing doesn't exist yet/, error.message)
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
    assert_equal [SailingDelayed, :boarding, :held_up, nil, nil], machine.moves[2].deconstruct
    assert_equal [:status, :not_boarding, "Take the next ferry.", nil, nil],
                 [machine.name, machine.refusal, machine.next, machine.accept, machine.because]
  end

  def aggregate(&) = Class.new(Pinky::Aggregate) { field :capacity, Integer }.tap { |kind| kind.class_eval(&) }

  def misdeclared(words, **options, &)
    options = { refusal: :no, **options }
    assert_match(words, assert_misdeclared { aggregate { machine(:status, **options, &) } }.message)
  end

  # tickoff's projects, from the review of #46.
  class ProjectCreated < Pinky::Event; end
  class ProjectRenamed < Pinky::Event; end
  class ProjectArchived < Pinky::Event; end
  class ProjectUnarchived < Pinky::Event; end

  class Project < Pinky::Aggregate
    machine :status, refusal: :archived, next: "Unarchive the project first, or pick another one." do
      on ProjectCreated, to: :active
      on ProjectRenamed, from: :active
      on ProjectArchived, from: :active, to: :archived, next: "Nothing to do: it is in the archive."
      on ProjectUnarchived, from: :archived, to: :active, refusal: :not_archived, next: "The project is already active."
    end

    evolve do
      creates(ProjectCreated) { |_| new }
      on ProjectRenamed
      on ProjectArchived
      on ProjectUnarchived
    end
  end

  def self.project(verb, *events, &guards)
    Class.new(Pinky::Operation) do
      public_send(verb, Project)
      emits(*events)
      class_eval(&guards) if guards
      define_method(:decide) { |*| [events.first.new] }
    end
  end

  Create = project(:creates, ProjectCreated)
  Rename = project(:changes, ProjectRenamed)
  Archive = project(:changes, ProjectArchived)
  Unarchive = project(:changes, ProjectUnarchived)

  def created = call(Create).value.fetch(:project_id)
  def archived = created.tap { |id| call(Archive, project_id: id) }
  def refusal(operation, id) = call(operation, project_id: id).refusal&.deconstruct

  def test_renaming_an_archived_project_gets_the_machine_s_refusal
    assert_equal [:archived, "needs: the project is active (it is archived)", "Unarchive the project first, or pick another one."],
                 refusal(Rename, archived)
  end

  def test_archiving_twice_gets_the_next_step_of_its_line
    assert_equal [:archived, "needs: the project is active (it is archived)", "Nothing to do: it is in the archive."], refusal(Archive, archived)
  end

  def test_unarchiving_an_active_project_gets_the_refusal_of_its_line
    assert_equal [:not_archived, "needs: the project is archived (it is active)", "The project is already active."], refusal(Unarchive, created)
    assert_nil refusal(Unarchive, archived)
  end

  def test_the_first_event_in_emits_decides_the_refusal
    codes = [[ProjectArchived, ProjectRenamed], [ProjectRenamed, ProjectArchived]].map do |events|
      refusal(self.class.project(:changes, *events), archived).last
    end

    assert_equal ["Nothing to do: it is in the archive.", "Unarchive the project first, or pick another one."], codes
  end

  def test_a_line_with_its_own_code_never_takes_the_machine_s_next_step
    machine = Pinky::Internal::Machine.new(:status, refusal: :archived, next: "Unarchive it first.")
    machine.on(ProjectUnarchived, from: :archived, to: :active, refusal: :not_archived)

    assert_equal [:not_archived, nil], machine.refusal_for(ProjectUnarchived)
  end

  def test_the_refusal_of_one_line_answers_for_the_event_in_every_status
    machine = Pinky::Internal::Machine.new(:status, refusal: :closed)
    machine.on(SailingDeparted, from: :boarding, to: :departed)
    machine.on(SailingDeparted, from: :held_up, to: :departed, refusal: :gone, next: "Take the next ferry.")

    assert_equal [:gone, "Take the next ferry."], machine.refusal_for(SailingDeparted)
  end

  def test_a_guard_with_a_line_s_code_takes_its_next_step
    guarded = self.class.project(:changes, ProjectRenamed) { requires("never", refusal: :not_archived) { |_, _| false } }

    assert_equal [:not_archived, "needs: never", "The project is already active."], refusal(guarded, created)
  end

  def test_a_line_s_refusal_that_can_not_be_right_is_refused
    misdeclared(/Pinky's own code/) { on SailingDeparted, from: :boarding, refusal: :not_found }
    misdeclared(/no status refuses it/) { on SailingScheduled, to: :boarding, refusal: :full }
    misdeclared(/on two lines/) do
      on SailingDeparted, from: :boarding, refusal: :gone
      on SailingDeparted, from: :held_up, next: "Wait."
    end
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
