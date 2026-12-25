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

  # Board's guard refuses with the invariant's code, so it is the guard that keeps the rule, and the one to tighten.
  def test_a_violation_past_a_guard_with_the_rules_code_says_to_tighten_that_guard
    finding = search(TOO_WEAK).findings.first

    assert_match(/\nNext: the guard "everyone boarding has a place" let this call through: tighten it\.\z/, finding.message)
  end

  def test_a_violation_with_no_guard_for_its_rule_says_to_add_one
    assert_match(/\nNext: add a guard that refuses this call, or correct decide or evolve\.\z/, search(Counting).findings.first.message)
  end

  def test_a_guard_too_strict_is_an_unjustified_refusal
    finding, *others = search(TOO_STRICT).findings

    assert_empty others
    assert_equal :unjustified_refusal, finding.kind
    assert_equal [[:schedule, 1], [:board, 1]], steps(finding)
    assert_match(/refused with :full \(needs: everyone boarding has a place\), but .*\nNext: /, finding.message)
    assert_match(/\nNext: if this guard protects a rule, give that rule the same refusal code \(:full\), or loosen the guard\.\z/,
                 finding.message)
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

  # Boarding a sailing that has departed is refused by the status guard, which Pinky derives from the machine: the
  # machine is the rule, so that refusal is never over-strict (RFC 0004).
  def test_a_call_the_machine_refuses_is_never_an_unjustified_refusal
    result = search(AS_WRITTEN)
    schedule, board, depart = %i[Schedule Board Depart].map { |name| AS_WRITTEN.const_get(name) }
    sailing = Pinky::Internal::Run.made(board.aggregate, 1)
    run = Pinky::Internal::Run.new(steps: [
      Pinky::Internal::Run::Step.new(kind: :call, operation: schedule, values: { capacity: 2 }),
      Pinky::Internal::Run::Step.new(kind: :call, operation: depart, values: { sailing_id: sailing }),
      Pinky::Internal::Run::Step.new(kind: :call, operation: board, values: { sailing_id: sailing, passengers: 1 })
    ])

    assert_equal [:accepted, :accepted, [:refused, :not_boarding]], run.replay.map { |o| o.code ? [o.verdict, o.code] : o.verdict }
    assert result.exhausted
    assert_empty result.findings
  end

  # tickoff's projects, where renaming the Inbox to "" breaks two rules with different codes (#68). The invariants are
  # written in `order`, and the Inbox guard refuses with `inbox_code`. With `kept_by` :ensures, the first rule in `order`
  # is Rename's postcondition instead, which is judged after the invariant. With `flow`, a flow whose only part is Rename
  # is exposed in its place.
  def self.inbox(order, inbox_code: :inbox_is_fixed, kept_by: :invariant, flow: false)
    # A flow is found through its module's name, so each one gets a constant.
    @inboxes = (@inboxes || 0) + 1
    const_set(:"Inbox#{@inboxes}", Module.new do
      extend Pinky::Module
      exposes :create, flow ? :rename_in_flow : :rename

      created = const_set(:Created, Class.new(Pinky::Event) { field :inbox, Integer })
      renamed = const_set(:Renamed, Class.new(Pinky::Event) { field :name, String })

      ensured = order.first if kept_by == :ensures
      rules = {
        inbox_is_fixed: ["the Inbox is called Inbox", proc { |project| project.inbox.zero? || project.name == "Inbox" }],
        no_name: ["a project has a name", proc { |project| !project.name.empty? }]
      }
      project = const_set :Project, Class.new(Pinky::Aggregate) {
        field :inbox, Integer
        field :name, String

        order.each do |code|
          sentence, rule = rules.fetch(code)
          invariant(sentence, refusal: code, &rule) unless code == ensured
        end

        evolve do
          creates(created) { |event| new(inbox: event.inbox, name: event.inbox.zero? ? "a" : "Inbox") }
          on(renamed) { |project, event| project.with(name: event.name) }
        end
      }

      const_set :Create, Class.new(Pinky::Operation) {
        creates project
        emits created
        input { field :inbox, Integer, min: 0, max: 1 }

        define_method(:decide) { |input| [created.new(inbox: input.inbox)] }
      }
      rename = const_set :Rename, Class.new(Pinky::Operation) {
        changes project
        emits renamed
        input { field :name, String }

        requires("the Inbox is never renamed", refusal: inbox_code) { |project, _input| project.inbox.zero? }
        requires("the new name isn't empty", refusal: :no_name) { |_project, input| !input.name.empty? }
        if ensured
          sentence, rule = rules.fetch(ensured)
          ensures(sentence, refusal: ensured) { |_before, after, _input| rule.call(after) }
        end

        define_method(:decide) { |_project, input| [renamed.new(name: input.name)] }
      }
      const_set(:RenameInFlow, Class.new(Pinky::Flow) { part rename })
    end)
  end

  ORDERS = [%i[inbox_is_fixed no_name], %i[no_name inbox_is_fixed]].freeze

  def test_a_guard_is_justified_by_any_rule_the_call_breaks_in_either_order
    ORDERS.each do |order|
      [{}, { kept_by: :ensures }, { flow: true }].each do |options|
        result = search(SearchTest.inbox(order, **options))

        assert_empty result.findings, "#{order} #{options}"
        assert result.exhausted
      end
    end
  end

  # The Inbox guard refuses with a code that no rule names, so it is still reported, whichever rule comes first.
  def test_a_guard_whose_code_no_broken_rule_names_is_reported_in_either_order
    ORDERS.each do |order|
      [{}, { kept_by: :ensures }, { flow: true }].each do |options|
        finding, *others = search(SearchTest.inbox(order, inbox_code: :locked, **options)).findings

        assert_empty others, "#{order} #{options}"
        assert_equal :unjustified_refusal, finding.kind
        assert_match(/\Arefused with :locked \((in Rename: )?needs: the Inbox is never renamed\)/, finding.message)
      end
    end
  end

  def test_unguarded_gives_the_codes_of_every_rule_it_would_break_in_the_order_they_are_written
    ORDERS.each do |order|
      rename = SearchTest.inbox(order).const_get(:Rename)
      inbox = rename.aggregate.new(inbox: 1, name: "Inbox")
      broken = Pinky::Internal::Transition.new(rename).unguarded(inbox, rename.input.new(name: ""))

      assert_equal [order, order.first], [broken.codes, broken.code]
    end
  end

  # A meter that fails on its own code: Read raises for a reading of 2, Reset gives an event that isn't in a list, and
  # Guarded would raise but a guard keeps every call out.
  module Metering
    extend Pinky::Module
    exposes :install, :read, :reset, :guarded

    class Installed < Pinky::Event; end

    class Reading < Pinky::Event
      field :value, Integer
    end

    class Meter < Pinky::Aggregate
      field :value, Integer

      evolve do
        creates(Installed) { |_| new(value: 0) }
        on(Reading) { |meter, event| meter.with(value: event.value) }
      end
    end

    class Install < Pinky::Operation
      creates Meter
      emits Installed

      def decide(_input) = [Installed.new]
    end

    class Read < Pinky::Operation
      changes Meter
      emits Reading
      input { field :value, Integer, min: 1, max: 2 }

      def decide(_meter, input)
        raise "the meter can't read #{input.value}" if input.value == 2

        [Reading.new(value: input.value)]
      end
    end

    class Reset < Pinky::Operation
      changes Meter
      emits Reading

      def decide(_meter, _input) = Reading.new(value: 0)
    end

    class Guarded < Pinky::Operation
      changes Meter
      emits Reading

      requires("never", refusal: :closed) { |_meter| false }

      def decide(_meter, _input) = nil.value
    end
  end

  def test_a_decide_that_raises_is_an_error_with_the_shortest_run
    errors = search(Metering).findings.select { |finding| finding.kind == :error }
    read = errors.find { |finding| finding.run.steps.last.operation == Metering::Read }

    assert_equal [[:install], [:read, 2]], steps(read)
    assert_equal "#{Metering::Read} raised RuntimeError: the meter can't read 2.\n" \
                 "Next: correct decide or evolve, or refuse this call with a guard.", read.message
    assert_equal %i[accepted error], read.run.replay.map(&:verdict)
  end

  # A Pinky::Violation that isn't a broken rule, here decide giving something that isn't a list, is an error too.
  def test_a_decide_that_gives_no_list_is_an_error_and_not_a_violation
    reset = search(Metering).findings.find { |finding| finding.run.steps.last.operation == Metering::Reset }

    assert_equal [:error, [[:install], [:reset]]], [reset.kind, steps(reset)]
    assert_match(/decided #<.*Reading.*>.\nNext: give a list of events, even for one.\z/, reset.message)
  end

  # Guarded's guard keeps its failing decide out: that is neither an error nor an unjustified refusal.
  def test_an_error_is_never_an_unjustified_refusal
    findings = search(Metering).findings

    assert_equal %i[error error], findings.map(&:kind)
    assert_empty findings.select { |finding| finding.run.steps.last.operation == Metering::Guarded }
  end

  # A module may expose a listing beside its operations. It decides nothing, so the search doesn't call it.
  module Listed
    extend Pinky::Module
    exposes :install, :meters

    class Installed < Pinky::Event; end

    class Meter < Pinky::Aggregate
      field :value, Integer
      evolve { creates(Installed) { |_| new(value: 0) } }
    end

    class Install < Pinky::Operation
      creates Meter
      emits Installed

      def decide(_input) = [Installed.new]
    end

    class Meters < Pinky::Listing
      reads Meter
      answers :value
    end
  end

  def test_an_exposed_listing_is_not_a_step
    result = search(Listed)

    assert_empty result.findings
    assert result.exhausted
    assert_equal 3, result.states
  end

  # Each call makes a new tally from four counts, so the first level alone has hundreds of states.
  module Tallies
    extend Pinky::Module
    exposes :count

    class Counted < Pinky::Event
      %i[a b c d].each { |name| field name, Integer }
    end

    class Tally < Pinky::Aggregate
      %i[a b c d].each { |name| field name, Integer }

      evolve { creates(Counted) { |event| new(a: event.a, b: event.b, c: event.c, d: event.d) } }
    end

    class Count < Pinky::Operation
      creates Tally
      emits Counted
      input { %i[a b c d].each { |name| field name, Integer, min: 0, max: 9 } }

      def decide(input) = [Counted.new(a: input.a, b: input.b, c: input.c, d: input.d)]
    end
  end

  def test_the_bound_on_states_holds_inside_a_level
    bounds = Pinky::Internal::Search::BOUNDS.with(states: 50)
    result = search(Tallies, bounds:)

    refute result.exhausted
    assert_equal 50, result.states
    assert_equal bounds, result.bounds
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
