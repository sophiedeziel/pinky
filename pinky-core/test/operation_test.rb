# frozen_string_literal: true

require "minitest/autorun"
require "pp"
require "pinky"

# Calls to the ferry company of RFCs 0004 and 0008.
class OperationTest < Minitest::Test
  class SailingScheduled < Pinky::Event
    field :capacity, Integer
    field :number, Integer
  end

  class PassengersBoarded < Pinky::Event
    field :passengers, Integer
  end

  class SailingRenamed < Pinky::Event
    field :name, String
  end

  class Sailing < Pinky::Aggregate
    field :capacity, Integer, max: 400
    field :aboard, Integer

    invariant("no more passengers are aboard than the ferry carries", refusal: :full, next: "Take the next ferry.") do |s|
      s.aboard <= s.capacity
    end

    evolve do
      creates(SailingScheduled) { |event| new(capacity: event.capacity, aboard: 0) }
      on(PassengersBoarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
      on SailingRenamed
    end

    def places_left = capacity - aboard
    def label = "#{places_left} left"
  end

  class Schedule < Pinky::Operation
    creates Sailing
    emits SailingScheduled
    input { field :capacity, Integer, min: 1 }
    requires("a ferry is not a raft", refusal: :too_small) { |input| input.capacity > 1 }
    ensures("a new sailing is empty") { |after, input| after.places_left == input.capacity }
    answers :number

    def decide(input) = [SailingScheduled.new(capacity: input.capacity, number: input.capacity * 10)]
  end

  class Board < Pinky::Operation
    changes Sailing
    emits PassengersBoarded
    input { field :passengers, Integer, min: 1 }
    requires("a group boards together", refusal: :too_many, next: "Split the group.") { |_, input| input.passengers <= 10 }
    requires("everyone boarding has a place", refusal: :full) { |sailing, input| input.passengers <= sailing.places_left }
    ensures("boarding takes exactly the places asked for") do |before, after, input|
      after.places_left == before.places_left - input.passengers
    end

    def decide(_sailing, input) = [PassengersBoarded.new(passengers: input.passengers)]
  end

  class ShowSailing < Pinky::Operation
    reads Sailing
    answers :capacity, places_left: Integer
  end

  # What Board would be without the guards that keep the rules, or with a decide that goes wrong.
  def self.operation(verb = :changes, *events, input: nil, **options, &decide)
    Class.new(Pinky::Operation) do
      public_send(verb, Sailing)
      emits(*events) if events.any?
      input(&input) if input
      answers(*options[:answers]) if options[:answers]
      define_method(:decide, &decide) if decide
    end
  end

  def setup = @store = Pinky::Internal::MemoryStore.new

  def call(operation, **values) = Pinky::Internal.call(operation, values, store: @store)
  def stream(id) = @store.transaction { |transaction| transaction.load(id) }
  def nowhere = @store.transaction { |transaction| break transaction.create(Sailing, []) }
  def scheduled(capacity) = call(Schedule, capacity:).value.fetch(:sailing_id)
  def places_left(id) = call(ShowSailing, sailing_id: id).value.fetch(:places_left)
  def refused(operation, **values) = call(operation, **values).then { |answer| [answer.ok?, answer.refusal.code] }

  def violation(operation, id, **values)
    before = stream(id)
    error = assert_raises(Pinky::Violation) { call(operation, sailing_id: id, **values) }
    assert_equal before, stream(id), "nothing is stored"
    assert_match(/^Next: ./, error.message)
    error.message
  end

  def test_creating_answers_with_the_id_and_the_values_it_names
    answer = call(Schedule, capacity: 40)

    assert_predicate answer, :ok?
    assert_nil answer.refusal
    assert_equal %i[sailing_id number], answer.value.keys
    assert_instance_of Pinky::Id, answer.value[:sailing_id]
    assert_equal 400, answer.value[:number]
    assert_predicate answer.value, :frozen?
  end

  def test_changing_answers_with_the_id_and_changes_one_aggregate
    id, other = scheduled(40), scheduled(40)

    assert_equal({ sailing_id: id }, call(Board, sailing_id: id, passengers: 3).value)
    assert_equal [37, 40], [places_left(id), places_left(other)]
  end

  def test_reading_answers_what_it_names_and_stores_nothing
    id = scheduled(40)
    before = stream(id)

    assert_equal({ capacity: 40, places_left: 40 }, call(ShowSailing, sailing_id: id).value)
    assert_equal before, stream(id)
  end

  def test_a_refusal_has_a_code_a_message_and_a_next_step
    id = scheduled(2)
    answer = call(Board, sailing_id: id, passengers: 11)

    refute_predicate answer, :ok?
    assert_nil answer.value
    assert_equal [:too_many, "needs: a group boards together", "Split the group."], answer.refusal.deconstruct
    assert_equal 2, places_left(id)
  end

  # What the console shows. PP is what irb prints with.
  def test_an_answer_is_shown_in_plain_words
    id = scheduled(2)
    shown = {
      call(ShowSailing, sailing_id: id) => "ok #{{ capacity: 2, places_left: 2 }.inspect}",
      call(Board, sailing_id: id, passengers: 11) => "refused :too_many: needs: a group boards together (Next: Split the group.)",
      call(Schedule, capacity: 1) => "refused :too_small: needs: a ferry is not a raft"
    }

    shown.each { |answer, text| assert_equal [text, text, "#{text}\n"], [answer.inspect, answer.to_s, answer.pretty_inspect] }
    refusal = call(Schedule, capacity: 1).refusal
    assert_equal ["refused :too_small: needs: a ferry is not a raft"] * 2, [refusal.inspect, refusal.pretty_inspect.chomp]
  end

  def test_a_guard_takes_the_next_step_of_a_rule_with_its_code
    assert_equal "Take the next ferry.", call(Board, sailing_id: scheduled(2), passengers: 3).refusal.next
    assert_nil call(Schedule, capacity: 1).refusal.next
  end

  # RFC 0004: its input, whether the aggregate exists, (its status, #18), then its guards as written.
  def test_a_call_wrong_in_several_ways_gets_the_first_no
    nowhere = self.nowhere

    assert_equal [false, :invalid_input], refused(Board, sailing_id: nowhere, passengers: 0)
    assert_equal [false, :not_found], refused(Board, sailing_id: nowhere, passengers: 99)
    assert_equal [false, :too_many], refused(Board, sailing_id: scheduled(2), passengers: 99)
    assert_equal [false, :full], refused(Board, sailing_id: scheduled(2), passengers: 3)
  end

  def test_an_id_that_is_missing_or_wrong_is_invalid_input
    assert_equal "sailing_id is missing", call(Board, passengers: 1).refusal.message
    assert_match(/sailing_id must be an id/, call(Board, sailing_id: 1, passengers: 1).refusal.message)
    assert_equal :invalid_input, call(Schedule, capacity: 3, sailing_id: scheduled(2)).refusal.code
  end

  class Pass < Pinky::Aggregate
    evolve { creates(SailingRenamed) { |_| new } }
  end

  def test_an_id_of_another_kind_is_invalid_input
    id = scheduled(2)
    key = id.send(:key)

    refusal = call(Board, sailing_id: Pinky::Internal.id(Pass, key), passengers: 1).refusal
    assert_equal :invalid_input, refusal.code
    assert_match(/sailing_id must be an id of .*Sailing, got an id of .*Pass\z/, refusal.message)
    assert_equal 2, places_left(id)
  end

  def test_a_misspelled_id_suggests_the_right_name
    assert_equal "sailng_id is not known here. Did you mean sailing_id?",
                 call(Board, sailng_id: scheduled(2), passengers: 1).refusal.message
  end

  def test_a_bare_rescue_does_not_swallow_a_violation
    overload = self.class.operation(:changes, PassengersBoarded) { |_, _| [PassengersBoarded.new(passengers: 3)] }
    id = scheduled(2)

    assert_raises(Pinky::Violation) do
      call(overload, sailing_id: id)
    rescue => e
      flunk "swallowed #{e.class}"
    end
  end

  def test_pinkys_own_refusals_say_what_to_do_next
    assert_equal "Correct the input, and call again.", call(Board).refusal.next
    missing = call(ShowSailing, sailing_id: nowhere).refusal
    assert_equal ["there is no such sailing", "Check the id, or create one first."], [missing.message, missing.next]
  end

  def test_a_broken_invariant_is_a_violation
    overload = self.class.operation(:changes, PassengersBoarded) { |_, _| [PassengersBoarded.new(passengers: 3)] }

    assert_match(/no more passengers are aboard/, violation(overload, scheduled(2)))
  end

  # assert_raises takes a subclass too, and an app would see its name, so the class itself is compared (#107).
  def test_a_broken_rule_raises_the_public_class_itself
    overload = self.class.operation(:changes, PassengersBoarded) { |_, _| [PassengersBoarded.new(passengers: 3)] }
    error = assert_raises(Pinky::Violation) { call(overload, sailing_id: scheduled(2)) }

    assert_equal Pinky::Violation, error.class
  end

  def test_a_broken_postcondition_is_a_violation
    lose_one = self.class.operation(:changes, PassengersBoarded) { |_, _| [PassengersBoarded.new(passengers: 1)] }
    lose_one.ensures("nobody boards") { |before, after, _| after.aboard == before.aboard }

    assert_match(/nobody boards/, violation(lose_one, scheduled(2)))
  end

  def test_a_violation_when_creating_stores_nothing
    create = self.class.operation(:creates, SailingScheduled) { |_| [SailingScheduled.new(capacity: 1, number: 1)] }
    create.ensures("never") { |_after, _input| false }

    assert_raises(Pinky::Violation) { call(create) }
    assert_empty @store.transaction { |transaction| transaction.list(Sailing) }
  end

  def test_the_rules_are_checked_after_the_whole_call
    # Three board and two leave: only the state after the call has to keep the rules.
    swap = self.class.operation(:changes, PassengersBoarded) do |_, _|
      [PassengersBoarded.new(passengers: 3), PassengersBoarded.new(passengers: -2)]
    end
    id = scheduled(2)

    assert_predicate call(swap, sailing_id: id), :ok?
    assert_equal 1, places_left(id)
  end

  def test_a_bad_value_in_decide_or_evolve_is_a_violation
    in_decide = self.class.operation(:changes, PassengersBoarded) { |_, _| [PassengersBoarded.new(passengers: 1.5)] }
    assert_match(/passengers must be an integer/, violation(in_decide, scheduled(2)))

    in_evolve = self.class.operation(:creates, SailingScheduled) { |_| [SailingScheduled.new(capacity: 401, number: 1)] }
    error = assert_raises(Pinky::Violation) { call(in_evolve) }
    assert_match(/capacity must be at most 400/, error.message)
  end

  def test_a_bare_rescue_in_decide_does_not_hide_a_bad_value
    hiding = self.class.operation(:changes, PassengersBoarded) do |_, _|
      [PassengersBoarded.new(passengers: 1.5)]
    rescue
      []
    end

    assert_match(/passengers must be an integer/, violation(hiding, scheduled(2)))
  end

  def test_a_guard_or_a_postcondition_that_gives_no_verdict_is_a_violation
    %i[requires ensures].each do |keyword|
      operation = self.class.operation(:changes, PassengersBoarded) { |_, _| [PassengersBoarded.new(passengers: 1)] }
      options = keyword == :requires ? { refusal: :full } : {}
      operation.public_send(keyword, "there is room", **options) { |sailing, *| sailing.places_left - 9 }

      assert_match(/"there is room" gave -7/, violation(operation, scheduled(2)))
    end
  end

  def test_any_other_error_stays_what_it_is_and_stores_nothing
    broken = self.class.operation(:changes, PassengersBoarded) { |_, _| Integer("three") }
    id = scheduled(2)

    error = assert_raises(ArgumentError) { call(broken, sailing_id: id) }
    assert_match(/three/, error.message)
    assert_equal 2, places_left(id)
  end

  def test_decide_gives_a_list_of_events_it_emits
    { "nil" => nil, "PassengersBoarded" => PassengersBoarded.new(passengers: 1),
      "doesn't emit" => [SailingRenamed.new(name: "Dawn")] }.each do |words, decided|
      operation = self.class.operation(:changes, PassengersBoarded) { |_, _| decided }
      assert_match(/#{words}/, violation(operation, scheduled(2)))
    end
  end

  def test_a_change_may_decide_that_nothing_happens_and_a_creation_may_not
    id = scheduled(2)
    assert_predicate call(self.class.operation(:changes, PassengersBoarded) { |_, _| [] }, sailing_id: id), :ok?
    assert_equal 1, stream(id).size

    assert_raises(Pinky::Violation) { call(self.class.operation(:creates, SailingScheduled) { |_| [] }) }
  end

  def test_an_answer_takes_the_last_event_that_has_the_value
    twice = self.class.operation(:changes, PassengersBoarded, SailingRenamed, answers: [:passengers]) do |_, _|
      [PassengersBoarded.new(passengers: 1), PassengersBoarded.new(passengers: 2), SailingRenamed.new(name: "Dawn")]
    end
    assert_equal 2, call(twice, sailing_id: scheduled(9)).value[:passengers]

    never = self.class.operation(:changes, PassengersBoarded, SailingRenamed, answers: [:passengers]) do |_, _|
      [SailingRenamed.new(name: "Dawn")]
    end
    assert_match(/answers passengers/, violation(never, scheduled(9)))
  end

  def test_a_computed_answer_has_the_type_it_says
    show = Class.new(Pinky::Operation) { reads Sailing; answers label: Integer }

    assert_match(/label must be an integer/, violation(show, scheduled(2)))
  end

  def test_the_transition_needs_no_store
    before = Sailing.new(capacity: 4, aboard: 1)
    outcome = Pinky::Internal::Transition.new(Board).run(before, Board.input.new(passengers: 2))

    assert_equal [PassengersBoarded.new(passengers: 2)], outcome.events
    assert_equal 3, outcome.after.aboard
  end

  def test_racing_calls_never_overload
    id = scheduled(20)
    answers = Array.new(8) { Thread.new { Array.new(5) { call(Board, sailing_id: id, passengers: 1).ok? } } }.flat_map(&:value)

    assert_equal 20, answers.count(true)
    assert_equal 0, places_left(id)
  end
end
