# frozen_string_literal: true

require "pinky/internal/proof"
require "pinky/internal/tla/evaluator/followed"
require_relative "evaluating"
require_relative "boats"

# One action of Values.tla compared with an operation of Boats for every value, as #181 will do it (RFC 0016, "Conformance",
# part 2). The library doesn't do it yet: this shows what its evaluator and its store are good for.
#
# Only production's Attempt says what the code does. It is given a real id, which may name a boat of this store, no boat of it, or
# one of another store, or one of another kind. The boat it names is any that the rules allow, with fields that nobody knows, and so are the inputs.
module Comparing
  include Evaluating

  Internal = Pinky::Internal
  Prover = Internal::Prover
  Followed = Evaluator::Followed
  Store = Evaluator::Store
  Boat = Boats.const_get(:Boat)
  # Of the boats, the call names OURS, there is BESIDE, there is no NOWHERE, and nothing is known about UNKNOWN.
  OURS, BESIDE, NOWHERE, ELSEWHERE, UNKNOWN = (1..5).map { |key| Internal.id(Boat, key) }
  # In every store there is a record that no spec can name. It is one of those that nobody knows, and a comparison of two stores sees it.
  UNNAMED = Internal.id(Pinky::Aggregate, 6)
  ANOTHER_KIND = Internal.id(Pinky::Aggregate, 7)

  # What a comparison found. `answers` has :accepted, or the condition that refused, for each path that agrees, and :another_kind
  # where the call isn't in the spec. `different` and `open` have a line for each path that some values take. In an open one, the code or
  # the spec has no answer, or nobody could follow it.
  Compared = Data.define(:answers, :conditions, :different, :open) do
    # Every path agrees, a call was accepted, and each condition of the action refused one.
    def proved? = different.empty? && open.empty? && ([:accepted, *conditions] - answers).empty?
  end

  # A transaction with the boat that the call names in it, or none.
  class Kept
    # The events that lead to a state: none has to be known.
    Stream = Data.define(:state) { def reduce(_) = state }

    attr_reader :written

    def initialize(state, made)
      @state = state
      @made = made
      @written = []
    end

    def load(_id) = @state && Stream.new(@state)
    def made?(_id) = @made
    def append(id, events) = @written << [id, events]
    def create(_kind, events) = NOWHERE.tap { |id| append(id, events) }
  end

  # The conditions of an action, which have a label, and all of it. One without any takes those of Board.
  def action(name)
    all = Evaluating.spec.root.definitions
    found = all.find { |one| one.name == name } or flunk "no #{name} in Values.tla"
    return found if labels(found).any?

    board = all.find { |one| one.name == "Board" }
    found.with(body: board.body.with(parts: labels(board) + [found.body]))
  end

  def labels(definition) = definition.body.parts.select { |part| part.form == :label }

  def compare(operation, action, paths: Prover::Exploration::MAX_PATHS, **solver)
    found = Compared.new(answers: [], conditions: labels(action).map(&:value).uniq, different: [], open: [])
    creates = operation.verb == :creates
    boats = Boat.machine.statuses.product([OURS]) + [[nil, NOWHERE], [nil, ELSEWHERE], [nil, ANOTHER_KIND]]
    Prover::Solver.open(**solver) do |z3|
      (creates ? [[nil, NOWHERE]] : boats).each { |status, id| add(z3, operation, action, status, id, paths, found) }
    end
    found
  end

  def add(solver, operation, action, status, id, paths, found)
    unknown = Internal::Proof::Unknowns.new("state", status ? Boat.fields : [])
    asked = Internal::Proof::Unknowns.new("input", operation.input.fields.map { |field| field.with(min: nil, max: nil) }) # any number, also one that is refused
    spec = Followed.new(Evaluating.spec, constants: { "One" => UNKNOWN, "Two" => BESIDE })
    followed = spec.paths(:beside, *unknown.names, *asked.names, max_paths: paths) do |beside, *integers|
      state = unknown.symbolic(integers.shift(unknown.names.size)).then { |fields| fields && status && Internal::Proof.state(Boat, fields, status) }
      input = asked.symbolic(integers)
      next if input.nil? || (status && !state) || (state && !Boat.invariants.all? { |rule| rule.holds?(state) })

      judge(spec, operation, action, before(state, id, beside), state, id, input)
    end
    followed.each { |path| settle(solver, path, found) }
  end

  # What a path comes to, when some values take it.
  def settle(solver, path, found)
    outcome = path.outcome
    kind, what = outcome.is_a?(Prover::Returned) ? outcome.value : [:open, said(outcome)]
    return if kind.nil?

    answer = solver.ask(path.conditions, path.unknowns)
    return if answer.is_a?(Prover::Unsatisfiable)
    return found.open << answer.message if answer.is_a?(Prover::Unsettled)

    case kind
    when :agrees then found.answers << what
    when :different then found.different << [what, answer.model]
    else found.open << what
    end
  end

  # The words for a path without an answer.
  def said(outcome)
    return "stopped: #{outcome.reason}, at #{outcome.location}" if outcome.is_a?(Prover::NoTranslation)

    error = outcome.error
    error.is_a?(Evaluator::Unevaluated) ? "no value: #{error.message}, at #{error.unit}.tla:#{error.line}" : "#{error.class}: #{error.message}"
  end

  def judge(spec, operation, action, before, state, id, input)
    creates = operation.verb == :creates
    attempt = Internal::Attempt.new(operation)
    kept = Kept.new(state, id != ELSEWHERE)
    values = creates ? input : { operation.id_name => id, **input }
    done = attempt.fits?(values) ? attempt.run(kept, (id unless creates), operation.input.new(**input)) : Internal::Input.refusal("")
    # RFC 0016, "The numbers allowed, compared and tried": such a call isn't in the spec, so the spec isn't asked.
    return done.is_a?(Internal::Refusal) && done.code == :invalid_input && kept.written.empty? ? [:agrees, :another_kind] : [:different, "an id of another kind isn't refused as invalid_input"] if id == ANOTHER_KIND

    given = action.parameters.zip([id, *input.values]).to_h
    refused = labels(action).find { |one| !spec.evaluate(one, before:, given:) }&.value
    if done.is_a?(Internal::Refusal)
      return [:different, "it wrote something, and refused"] if kept.written.any?

      return refused == done.code.to_s ? [:agrees, refused] : [:different, "the code refuses with #{done.code}, and the spec with #{refused || "nothing"}"]
    end
    return [:different, "the code accepts, and the spec refuses with #{refused}"] if refused

    after = before.merge("sailing" => creates ? before["sailing"].over(map(id => boat(done.after))) : before["sailing"].put(id, boat(done.after)))
    return [:different, "the state after isn't the spec's"] unless spec.evaluate(action.body, before:, after:, given:)

    free = after.keys.find { |name| free?(spec, action, name, before:, after:, given:) }
    free ? [:different, "the spec leaves #{free} free"] : [:agrees, :accepted]
  end

  # The whole state before, with the boats and the passes that nobody knows.
  def before(state, id, beside)
    boats = { UNNAMED => record(changed: 0), BESIDE => boat_of(aboard: beside, capacity: 5, name: "b", captain: BESIDE, status: "boarding") }
    boats[id] = boat(state) if state
    { "sailing" => Store.new(boats, missing: state ? [NOWHERE] : [NOWHERE, ELSEWHERE]), "pass" => Store.new({ UNNAMED => record(changed: 0), BESIDE => record(rides: beside) }) }
  end

  def boat(state) = boat_of(**%i[aboard capacity name captain].to_h { |name| [name, state.instance_variable_get(:"@#{name}")] }, status: state.status.to_s)
  def boat_of(**fields) = record(**fields)

  # Whether the action also holds when a record of this variable that it can't name has changed. What stops here is open.
  def free?(spec, action, name, before:, after:, given:)
    spec.evaluate(action.body, before:, after: after.merge(name => after[name].put(UNNAMED, record(changed: 1))), given:)
  end
end
