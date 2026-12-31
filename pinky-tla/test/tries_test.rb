# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/call"
require_relative "support/evaluating"
require_relative "support/boats"

# Operations that the prover can't follow, compared with the actions of Values.tla by real calls. The spec was recorded, so no test starts Java.
class TriesTest < Minitest::Test
  include Evaluating

  Conformance = TLA::Conformance
  Internal = Pinky::Internal
  Pass = Class.new(Pinky::Aggregate) { def self.name = "Passes::Pass" }
  BOAT = Boats.const_get(:Boat)
  KINDS = { "sailing" => BOAT, "pass" => Pass }.freeze
  # The number again, in a way that the prover can't follow.
  AGAIN = ->(number) { number.digits.each_with_index.sum { |digit, place| digit * (10**place) } }

  # Board with a decide of its own, which is given the boat and the people. It is taken away after the test.
  def boarding(&people)
    people ||= ->(_, number) { AGAIN.call(number) }
    boarded = Boats.const_get(:Boarded)
    operation = Class.new(Pinky::Operation) do
      define_singleton_method(:name) { "Boats::Board" }
      define_singleton_method(:to_s) { "Boats::Board" }
      changes BOAT
      emits boarded
      input { field :people, Integer, min: 1, max: 20 }
      requires("there is room", refusal: :full) { |boat, input| boat.aboard + input.people <= boat.capacity }
      define_method(:decide) { |boat, input| [boarded.new(people: people.call(boat, input.people))] }
    end
    operation
  end

  # What the search of the app reached, and how it went.
  def searched(**bounds)
    reached = Internal::Proof::Reached.new
    [reached, Internal::Search.run(Boats, bounds: Internal::Search::BOUNDS.with(steps: 3, per_kind: 1, **bounds)) { |system, steps| reached.add(system, steps) }]
  end

  def compare(operation, name = "Board", tries: Conformance::Tries.new(*searched))
    all = Evaluating.spec.root.definitions
    found = all.find { |one| one.name == name } || flunk("no #{name} in Values.tla")
    conditions = all.find { |one| one.name == "Board" }.body.parts.select { |part| part.form == :label }
    found = found.with(body: conditions.first.with(form: :operator, value: "/\\", parts: conditions + [found.body])) if found.body.parts.none? { |part| part.form == :label }
    names = found.parameters.zip([operation.id_name.name, *operation.input.fields.map { |field| field.name.name }]).to_h
    found = found.with(parameters: names.values, body: renamed(found.body, names))
    Internal::Prover::Solver.open { |z3| Conformance::Call.new(Evaluating.spec, KINDS, operation, found, z3, tries:).result }
  end

  def renamed(expression, names)
    value = expression.form == :parameter ? names.fetch(expression.value, expression.value) : expression.value
    expression.with(value:, parts: expression.parts.map { |part| renamed(part, names) }, definitions: expression.definitions.map { |one| one.with(body: renamed(one.body, names)) })
  end

  def test_what_the_prover_can_not_follow_is_searched_and_never_done
    alone = compare(boarding, tries: nil)
    assert_equal :open, alone.status
    assert_match(/\APinky can't follow it: /, alone.reasons.first)

    found = compare(boarding)
    # No note: each condition refused some call, :invalid_input among them, so a value past a limit was tried.
    assert_equal [:searched, [], []], [found.status, found.reasons, found.notes]
    assert_equal found.searched.calls, found.searched.tried
    assert_match(/\A(\d+) of \1 calls tried, from the states of a search: searched up to 3 steps, with 1 of each kind/, found.searched.words)
    assert_nil found.run
  end

  # What the prover can follow stays proved, and no call is made.
  def test_a_proof_is_not_replaced
    found = compare(Boats.const_get(:Board))
    assert_equal [:done, nil], [found.status, found.searched]
    found = compare(Boats.const_get(:Board), "Board_wrong_at_ten")
    assert_equal [:open, nil], [found.status, found.searched]
  end

  def test_a_difference_is_open_with_a_run_that_shows_it
    found = compare(boarding { |_, number| AGAIN.call(number) + 1 })
    assert_equal :open, found.status
    assert_match(/the state after isn't the spec's/, found.reasons.join)
    assert_equal ["Boats::Sail", "Boats::Board"], found.run.steps.map { |step| step.operation.to_s }.values_at(0, -1)
    assert_operator found.searched.tried, :>, 0
  end

  # Pinky refuses a value past a limit before the code that can't be followed, so the proof still finds this. No call is made then.
  def test_what_the_proof_finds_is_enough
    found = compare(boarding, "Board_one_more")
    assert_equal [:open, nil], [found.status, found.searched]
    assert_match(/the code refuses with :invalid_input, .*input people 21/, found.reasons.join)
  end

  def test_a_missing_id_and_one_of_another_kind_are_tried
    found = compare(boarding, "Board_never_missing")
    assert_equal :open, found.status
    assert_match(/the spec has no value there: a store that has nothing for an id/, found.reasons.join)
  end

  def test_what_the_code_raises_is_open
    [RuntimeError, NotImplementedError].each do |error|
      found = compare(boarding { |_, number| AGAIN.call(number) == 2 ? raise(error, "no") : AGAIN.call(number) })
      assert_equal :open, found.status, error
      assert_includes found.reasons, "the code raises #{error}: no"
    end
  end

  # The search reached no boat, so every call is refused.
  def test_no_call_that_gets_through_is_open
    found = compare(boarding, tries: Conformance::Tries.new(*searched(steps: 0)))
    assert_equal [:open, ["none of the calls tried got through, so nothing was compared"]], [found.status, found.reasons]
    assert_operator found.searched.tried, :>, 0
  end

  # What Pinky can't work out in the spec isn't compared by real calls either.
  def test_what_nobody_can_follow_in_the_spec_stays_open
    found = compare(boarding, "Board_every")
    assert_equal [:open, nil], [found.status, found.searched]
    assert_match(/\APinky can't follow it: /, found.reasons.first)
  end

  def test_at_most_so_many_calls_are_made_and_the_row_says_so
    reached, search = searched
    found = compare(boarding, tries: Conformance::Tries.new(reached, search, most: 40))
    assert_equal 40, found.searched.tried
    assert_operator found.searched.calls, :>, 40
    assert_match(/\A40 of [\d,]+ calls tried, /, found.searched.words)
    assert_equal 20_000, Conformance::Tries::MOST
  end

  # The same calls each time, no two alike, and every value of a field among them.
  def test_the_calls_of_a_part_are_spread
    reached, search = searched
    calls = lambda do |most|
      found = []
      tries = Conformance::Tries.new(reached, search, most:)
      tries.each(boarding, own: 1, elsewhere: 2, other: 3, past: [:people]) { |try| found << [try.id, try.state, try.values] }
      found
    end
    some = calls.call(60)
    assert_equal some, calls.call(60)
    assert_equal 60, some.uniq.size
    all = calls.call(100_000)
    assert_equal all.uniq.size, all.size
    assert_empty some - all
    assert_equal [0, 1, 2, 19, 20, 21], all.map { |_, _, values| values.fetch(:people) }.uniq.sort
    assert_equal all.map { |_, _, values| values }.uniq.size, some.map { |_, _, values| values }.uniq.size
  end

  # Each call of an operation: the id, the state before and the values.
  def calls_of(operation, most: 100_000)
    reached, search = searched
    found = []
    Conformance::Tries.new(reached, search, most:).each(operation, own: 1, elsewhere: 2, other: 3, past: []) { |try| found << [try.id, try.state, try.values] }
    found
  end

  # Call gives Tries its id of another kind, and the code has to refuse it. Here it takes it, in a way that the prover can't follow, so only
  # a real call with that id shows the difference.
  def test_a_call_is_tried_with_an_id_of_another_kind
    operation = boarding
    judged = operation.input.method(:fit?)
    operation.input.define_singleton_method(:fit?) do |values, *asked|
      other = values.key?(:boat_id) && values[:boat_id].kind != BOAT
      (other && AGAIN.call(values.fetch(:people, 1)).positive?) || judged.call(values, *asked)
    end
    found = compare(operation)
    assert_equal :open, found.status
    assert_kind_of Conformance::Tries::Bound, found.searched
    assert_includes found.reasons, "the code takes an id of another kind"
  end

  # The record itself, one that isn't there, and an id of another kind.
  def test_every_kind_of_id_is_tried
    assert_equal [1, 2, 3], calls_of(boarding).map(&:first).uniq.sort
  end

  # A postcondition asks only for calls that start from a record that the search reached.
  def test_calls_can_start_only_from_reached_records
    reached, search = searched
    all = []
    tries = Conformance::Tries.new(reached, search)
    tries.each(boarding, own: 1, elsewhere: nil, other: nil, past: []) { |try| all << try }
    assert_equal [1], all.map(&:id).uniq
    assert(all.all?(&:state))
    assert_equal all.map(&:state).uniq.size, tries.states(BOAT, 1).size
  end

  # The cap takes the calls that RFC 0023's shuffle picks, and not the first ones.
  def test_the_capped_calls_are_the_ones_the_search_would_pick
    all = calls_of(boarding)
    assert_equal all.values_at(*Pinky::Internal::Search::Inputs.places(all.size, 60)), calls_of(boarding, most: 60)
  end

  # Every combination of the values of several fields, once each.
  def test_several_fields_are_combined
    sail = Boats.const_get(:Sail)
    all = calls_of(sail)
    sizes = %i[capacity name captain].map { |name| all.map { |_, _, values| values.fetch(name) }.uniq.size }
    assert_equal [sizes.reduce(:*), all.size], [all.size, all.uniq.size]
  end

  # An id field that holds the record's own id is given the comparison's id for it, as the spec names the record.
  def test_a_record_is_given_its_own_id
    keeper = Class.new(Pinky::Operation) do
      define_singleton_method(:name) { "Boats::Keep" }
      changes BOAT
      emits Boats.const_get(:Boarded)
      input { field :other, Pinky::Id }
      define_method(:decide) { |_, _| [] }
    end
    all = calls_of(keeper)
    assert(all.any? { |id, state, values| id == 1 && state && values.fetch(:other) == 1 })
  end

  # A state that holds its own id in a field has the comparison's id there, as the values do. Else no call would give what it holds.
  def test_a_state_that_holds_its_own_id_is_named_as_the_values_are
    made = Internal::Run.made(BOAT, 1)
    reached = Internal::Proof::Reached.new
    reached.add({ made => Internal::Proof.state(BOAT, { aboard: 0, capacity: 5, name: "a", captain: made }, :boarding) }, [])
    keeper = Class.new(Pinky::Operation) do
      define_singleton_method(:name) { "Boats::Keep" }
      changes BOAT
      emits Boats.const_get(:Boarded)
      input { field :other, Pinky::Id }
      define_method(:decide) { |_, _| [] }
    end
    found = []
    Conformance::Tries.new(reached, searched.last).each(keeper, own: 1, elsewhere: 2, other: nil, past: []) { |try| found << try }
    own = found.select(&:state)
    assert_equal [1], own.map { |try| try.state.captain }.uniq
    assert(own.any? { |try| try.values.fetch(:other) == 1 })
    assert_equal made, own.first.run.steps.last.values.fetch(:boat_id)
  end

  # A message that isn't text is still a difference, and doesn't stop the comparison.
  def test_what_the_code_raises_in_bytes_is_open
    found = compare(boarding { |_, number| AGAIN.call(number) == 2 ? raise("no \xFF") : AGAIN.call(number) })
    assert_equal :open, found.status
    assert_includes found.reasons, "the code raises RuntimeError: no \uFFFD"
  end

  def test_a_search_that_stopped_says_so
    found = compare(boarding, tries: Conformance::Tries.new(*searched(states: 6)))
    assert_equal :searched, found.status
    assert_match(/calls tried, from the states of a search: searched, stopped early: at 6 states/, found.searched.words)
  end
end
