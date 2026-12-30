# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/call"
require_relative "support/evaluating"
require_relative "support/boats"

# The operations of Boats compared with the actions of Values.tla, for every value. The spec was recorded, so no test starts Java.
class CallTest < Minitest::Test
  include Evaluating

  Conformance = TLA::Conformance
  Pass = Class.new(Pinky::Aggregate) { def self.name = "Passes::Pass" }
  KINDS = { "sailing" => Boats.const_get(:Boat), "pass" => Pass }.freeze
  AFTER = /\Athe state after isn't the spec's \(line \d+\), for example with /

  # The action with the names that the operation gives its inputs. One without a condition takes those of Board. `never` is one more label,
  # on a condition that always holds.
  def action(name, operation, never: nil)
    all = Evaluating.spec.root.definitions
    found = all.find { |one| one.name == name } || flunk("no #{name} in Values.tla")
    conditions = all.find { |one| one.name == "Board" }.body.parts.select { |part| part.form == :label }
    found = found.with(body: conditions.first.with(form: :operator, value: "/\\", parts: conditions + [found.body])) if found.body.parts.none? { |part| part.form == :label }
    found = found.with(body: found.body.with(parts: [always(never, found.body), *found.body.parts])) if never
    names = found.parameters.zip([operation.id_name.name, *operation.input.fields.map { |field| field.name.name }]).to_h
    found.with(parameters: names.values, body: renamed(found.body, names))
  end

  def always(label, body) = body.with(form: :label, value: label, parts: [body.with(form: :operator, value: "TRUE", parts: [])])

  def renamed(expression, names)
    value = expression.form == :parameter ? names.fetch(expression.value, expression.value) : expression.value
    expression.with(value:, parts: expression.parts.map { |part| renamed(part, names) },
                    definitions: expression.definitions.map { |one| one.with(body: renamed(one.body, names)) })
  end

  def compare(name, **)
    operation = Boats.const_get(name[/\A[A-Z][a-z]+/])
    Pinky::Internal::Prover::Solver.open { |z3| Conformance::Call.new(Evaluating.spec, KINDS, operation, action(name, operation, **), z3).result }
  end

  def assert_done(*names, notes: [])
    names.each { |name| assert_equal [:done, [], notes], compare(name).then { |found| [found.status, found.reasons, found.notes] }, name }
  end

  def assert_open(words, *names)
    names.each do |name|
      found = compare(name)
      assert_equal [:open, []], [found.status, found.notes], name
      assert found.reasons.any? { |reason| reason.match?(words) }, [name, found.reasons].inspect
    end
  end

  def test_a_call_that_does_what_its_action_says_is_done
    assert_done "Board", "Rename", "Sail", "Board_over", "Board_in_a_let", "Board_quiet_there"
    # Wrong only where a rule of the module is broken.
    assert_done "Board_wrong_against_a_rule"
  end

  def test_a_refusal_that_differs_is_open
    assert_open(/\Athe code refuses with :invalid_input, and the spec allows it, .*input people 21\z/, "Board_one_more")
    assert_open(/\Athe code refuses with :not_boarding, and the spec refuses with :full, /, "Board_full_first")
    assert_open(/\Athe code refuses with :blank, and the spec allows it, /, "Rename_to_blank")
  end

  def test_a_state_after_that_differs_is_open_also_where_no_run_gets
    assert_open(/#{AFTER}.*input people 10\z/, "Board_wrong_at_ten")
    assert_open(/#{AFTER}.*state capacity 777, /, "Board_wrong_where_no_run_gets")
    assert_open(AFTER, "Sail_with_one")
  end

  # The code has to give the state of a way whose conditions hold there. In Board_ways_crossed it gives the other one's.
  def test_each_way_is_compared_where_its_conditions_hold
    assert_done "Board_ways", "Board_if"
    assert_open(/#{AFTER}.*input people 1\z/, "Board_ways_crossed")
    assert_open(/#{AFTER}.*input people 2\z/, "Board_ways_crossed")
  end

  # RFC 0016 asks that the state after is one that the spec allows.
  def test_a_spec_that_allows_more_is_done_and_says_so
    assert_done "Sail_or_one_more", notes: ["the spec also allows another state after this call"]
  end

  # RFC 0016 lists it as a possible mistake in the design.
  def test_a_condition_that_never_refuses_is_named
    found = compare("Board", never: "too_late")

    assert_equal [:done, [], ["too_late never refuses"]], [found.status, found.reasons, found.notes]
  end

  # In TLA+ the second value is a condition. With another one the action can't be taken, and nothing says how the call is refused.
  def test_a_variable_that_is_given_twice
    assert_done "Board_twice_the_same"
    error = assert_raises(TLA::NoAnswer) { compare("Board_twice") }
    assert_match(/\AValues\.tla:\d+: Board_twice can't be taken for some values, and no condition with a label says how they are refused\./, error.message)
  end

  def test_what_nobody_can_follow_is_open
    assert_open(/\APinky can't follow it: it asks for every id of a store, at Values\.tla:\d+\z/, "Board_every")
    assert_open(/\Athe spec has no value there: a store that has nothing for an id, at Values\.tla:\d+\z/, "Board_never_missing")
  end

  # RFC 0016: such a row is never done, even when nothing else differs, and it isn't no answer either.
  def test_what_a_person_still_has_to_write_is_open
    assert_open(/\Aa person still has to write what the export couldn't follow: app\/boats\.rb:12 \(Values\.tla:\d+\)\z/, "Board_unwritten")
    assert_open(/app\/boats\.rb:14/, "Board_unwritten_unasked")
  end

  # Not no answer: that would hide every other row of a module that is half built.
  def test_other_inputs_are_open
    operation = Boats.const_get(:Board)
    crew = action("Board", operation).then { |one| one.with(parameters: [one.parameters.first, "crew"]) }
    found = Conformance::Call.new(Evaluating.spec, KINDS, operation, crew, nil).result

    assert_equal [:open, ["the spec takes boat_id, crew, and the code takes boat_id, people, so nothing was compared"]], [found.status, found.reasons]
  end
end
