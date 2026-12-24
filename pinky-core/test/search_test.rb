# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

# RFC 0007's ferry, with the three guards it tried on Board, and runs of steps.
class SearchTest < Minitest::Test
  # Counts the stores made while it watches, and the transactions of the app's one store.
  module Watched
    class << self
      attr_accessor :on, :made, :touched
    end

    def self.prepended(store) = store.singleton_class.prepend(Made)

    module Made
      def new(...) = super.tap { Watched.made += 1 if Watched.on }
    end

    def transaction(...)
      Watched.touched += 1 if Watched.on && equal?(Pinky::Internal::STORE)
      super
    end
  end
  Pinky::Internal::MemoryStore.prepend(Watched)

  def self.ferry(guard)
    Module.new do
      extend Pinky::Module
      exposes :schedule, :board, :depart

      events = {
        SailingScheduled: Class.new(Pinky::Event) { field :capacity, Integer },
        PassengersBoarded: Class.new(Pinky::Event) { field :passengers, Integer },
        SailingDeparted: Class.new(Pinky::Event)
      }
      events.each { |name, event| const_set(name, event) }

      const_set :Sailing, Class.new(Pinky::Aggregate) {
        field :capacity, Integer
        field :aboard, Integer

        invariant("no more passengers are aboard than the ferry carries", refusal: :full) { |s| s.aboard <= s.capacity }

        machine :status, refusal: :not_boarding do
          on events[:SailingScheduled], to: :boarding
          on events[:PassengersBoarded], from: :boarding
          on events[:SailingDeparted], from: :boarding, to: :departed
        end

        evolve do
          creates(events[:SailingScheduled]) { |event| new(capacity: event.capacity, aboard: 0) }
          on(events[:PassengersBoarded]) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
          on events[:SailingDeparted]
        end

        def places_left = capacity - aboard
      }
      sailing = const_get(:Sailing)

      const_set :Schedule, Class.new(Pinky::Operation) {
        creates sailing
        emits events[:SailingScheduled]
        input { field :capacity, Integer, min: 1, max: 2 }

        define_method(:decide) { |input| [events[:SailingScheduled].new(capacity: input.capacity)] }
      }
      const_set :Board, Class.new(Pinky::Operation) {
        changes sailing
        emits events[:PassengersBoarded]
        input { field :passengers, Integer, min: 1 }

        requires("everyone boarding has a place", refusal: :full, &guard)
        ensures("boarding takes exactly the places asked for") do |before, after, input|
          after.places_left == before.places_left - input.passengers
        end

        define_method(:decide) { |_sailing, input| [events[:PassengersBoarded].new(passengers: input.passengers)] }
      }
      const_set :Depart, Class.new(Pinky::Operation) {
        changes sailing
        emits events[:SailingDeparted]

        define_method(:decide) { |_sailing, _input| [events[:SailingDeparted].new] }
      }
    end
  end

  AS_WRITTEN = ferry(proc { |sailing, input| input.passengers <= sailing.places_left })
  TOO_WEAK = ferry(proc { |sailing, input| input.passengers <= sailing.capacity })
  TOO_STRICT = ferry(proc { |sailing, input| input.passengers < sailing.places_left })

  def search(...) = Pinky::Internal::Search.run(...)

  # Each step of a finding's run, in words: the operation and its input, without its own id.
  def steps(finding)
    finding.run.steps.map do |step|
      operation = step.operation
      [Pinky::Internal::Names.snake(operation.name.split("::").last), *step.values.except(operation.id_name).values]
    end
  end

  def test_the_guard_as_written_finds_nothing_within_the_bounds
    result = search(AS_WRITTEN)

    assert_empty result.findings
    assert result.exhausted
    assert_equal Pinky::Internal::Search::BOUNDS, result.bounds
    assert_operator result.states, :>, 1
  end

  def test_a_guard_too_weak_is_found_by_the_shortest_run_that_overloads
    finding, *others = search(TOO_WEAK).findings

    assert_empty others
    assert_equal :violation, finding.kind
    assert_equal [[:schedule, 1], [:board, 1], [:board, 1]], steps(finding)
    assert_equal 3, finding.run.size
    assert_match(/broke the rule "no more passengers are aboard than the ferry carries".\nNext: /, finding.message)
  end

  def test_a_guard_too_strict_is_an_unjustified_refusal
    finding, *others = search(TOO_STRICT).findings

    assert_empty others
    assert_equal :unjustified_refusal, finding.kind
    assert_equal [[:schedule, 1], [:board, 1]], steps(finding)
    assert_match(/refused with :full \(needs: everyone boarding has a place\), but .*\nNext: /, finding.message)
  end

  # Its last step is the one that goes wrong, and the replay through the app's own calls shows it.
  def test_a_counterexample_is_played_again_as_plain_ruby
    run = search(TOO_WEAK).findings.first.run
    outcomes = run.replay

    assert_equal %i[accepted accepted violation], outcomes.map(&:verdict)
    assert_equal %i[accepted refused], search(TOO_STRICT).findings.first.run.replay.map(&:verdict)
  end

  def test_the_search_loads_no_store
    Watched.on = true
    Watched.made = Watched.touched = 0
    search(AS_WRITTEN)

    assert_equal [0, 0], [Watched.made, Watched.touched]
  ensure
    Watched.on = false
  end

  def test_a_replay_uses_a_store_of_its_own
    Watched.on = true
    Watched.made = Watched.touched = 0
    search(TOO_WEAK)

    assert_equal [1, 0], [Watched.made, Watched.touched]
  ensure
    Watched.on = false
  end

  def test_two_searches_give_the_same_result
    assert_equal search(TOO_WEAK), search(TOO_WEAK)
    assert_equal search(TOO_STRICT), search(TOO_STRICT)
  end

  # A counter that adds 1 or 2, and may never go past 3: adding 1 four times breaks it too, but later.
  module Counting
    extend Pinky::Module
    exposes :start, :add

    class Started < Pinky::Event; end

    class Added < Pinky::Event
      field :amount, Integer
    end

    class Counter < Pinky::Aggregate
      field :total, Integer
      invariant("the total stays at 3 or below") { |counter| counter.total <= 3 }

      evolve do
        creates(Started) { |_| new(total: 0) }
        on(Added) { |counter, event| counter.with(total: counter.total + event.amount) }
      end
    end

    class Start < Pinky::Operation
      creates Counter
      emits Started

      def decide(_input) = [Started.new]
    end

    class Add < Pinky::Operation
      changes Counter
      emits Added
      input { field :amount, Integer, min: 1, max: 2 }

      def decide(_counter, input) = [Added.new(amount: input.amount)]
    end
  end

  def test_the_shortest_run_is_reported
    finding, *others = search(Counting).findings

    assert_empty others
    assert_equal [[:start], [:add, 2], [:add, 2]], steps(finding)
  end

  # tickoff's projects, where renaming forgets to come back from the archive.
  module Projects
    extend Pinky::Module
    exposes :create, :archive, :rename

    class Created < Pinky::Event; end
    class Archived < Pinky::Event; end
    class Renamed < Pinky::Event; end

    class Project < Pinky::Aggregate
      machine :status, refusal: :archived do
        on Created, to: :active
        on Archived, from: :active, to: :archived
        on Renamed, from: :active
      end

      evolve do
        creates(Created) { |_| new }
        on Archived
        on Renamed
      end
    end

    class Create < Pinky::Operation
      creates Project
      emits Created

      def decide(_input) = [Created.new]
    end

    class Archive < Pinky::Operation
      changes Project
      emits Archived

      def decide(_project, _input) = [Archived.new]
    end

    # Archives and renames in one call, which the machine doesn't allow.
    class Rename < Pinky::Operation
      changes Project
      emits Renamed, Archived

      def decide(_project, _input) = [Archived.new, Renamed.new]
    end
  end

  def test_a_move_the_machine_does_not_allow_is_a_broken_rule
    finding, *others = search(Projects).findings

    assert_empty others
    assert_equal :violation, finding.kind
    assert_equal [[:create], [:rename]], steps(finding)
    assert_match(/Renamed while the project is archived, which its machine doesn't allow.\nNext: /, finding.message)
  end

  def test_the_bounds_stop_the_search
    bounds = Pinky::Internal::Search::BOUNDS.with(states: 3)
    result = search(AS_WRITTEN, bounds:)

    refute result.exhausted
    assert_equal bounds, result.bounds
  end

  def board(guard) = guard.const_get(:Board)
  def sailing(capacity, aboard) = board(AS_WRITTEN).aggregate.evolve.fold(events(capacity, aboard))

  def events(capacity, aboard, ferry = AS_WRITTEN)
    [ferry.const_get(:SailingScheduled).new(capacity:), *(ferry.const_get(:PassengersBoarded).new(passengers: aboard) if aboard.positive?)]
  end

  # `unguarded` is `run` with the written guards said yes to, so whenever `run` accepts, both give the same.
  def test_unguarded_does_what_run_does_when_the_guards_say_yes
    compared = 0
    [AS_WRITTEN, TOO_WEAK, TOO_STRICT].each do |ferry|
      operation = board(ferry)
      transition = Pinky::Internal::Transition.new(operation)
      kind = operation.aggregate
      depart = ferry.const_get(:SailingDeparted).new
      (1..2).to_a.product((0..2).to_a, [false, true], (1..3).to_a).each do |capacity, aboard, departed, passengers|
        before = kind.evolve.fold([*events(capacity, aboard, ferry), *(depart if departed)])
        input = operation.input.new(passengers:)
        outcome = begin
          transition.run(before, input)
        rescue Pinky::Violation => e
          e
        end
        unguarded = transition.unguarded(before, input)

        case outcome
        when Pinky::Internal::Transition::Accepted then assert_equal outcome, unguarded
        when Pinky::Violation then assert_equal outcome.message, "#{operation} #{unguarded.problem}.\nNext: #{unguarded.next_step}"
        when Pinky::Internal::Refusal
          outcome.code == :not_boarding ? assert_equal(outcome, unguarded) : refute_kind_of(Pinky::Internal::Refusal, unguarded)
        end
        compared += 1 if outcome.is_a?(Pinky::Internal::Transition::Accepted)
      end
    end
    assert_operator compared, :>, 5
  end

  def test_unguarded_names_the_code_of_the_rule_it_would_break
    broken = Pinky::Internal::Transition.new(board(AS_WRITTEN)).unguarded(sailing(1, 1), board(AS_WRITTEN).input.new(passengers: 1))

    assert_equal [:full, "no more passengers are aboard than the ferry carries"], [broken.code, broken.rule.sentence]
  end

  def step(kind) = Pinky::Internal::Run::Step.new(kind:, operation: board(AS_WRITTEN), values: {})

  def test_a_run_with_a_step_of_an_unknown_kind_is_neither_played_nor_counted
    run = Pinky::Internal::Run.new(steps: [step(:call), step(:crash)])

    [-> { run.replay }, -> { run.size }].each do |refused|
      error = assert_raises(ArgumentError, &refused)
      assert_match(/the kind :crash, which this version of Pinky doesn't know.*\nNext: .+\.\z/m, error.message)
    end
    assert_equal %i[call crash], run.steps.map(&:kind)
  end
end
