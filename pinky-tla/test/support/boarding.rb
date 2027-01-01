# frozen_string_literal: true

require "pinky/internal/tla/conformance/call"
require_relative "evaluating"
require_relative "boats"

# Board of Boats, in a way that the prover can't follow, compared with an action of support/specs/Values.tla. The spec was recorded, so no
# test starts Java.
module Boarding
  Conformance = Pinky::Internal::TLA::Conformance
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

  # The operation compared with the action `name`, by real calls with `tries`. An action without conditions takes those of Board.
  def compare(operation, name, tries:)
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
end
