# frozen_string_literal: true

require_relative "tally"
require_relative "watching"

module Pinky
  module Internal
    module TLA
      module Conformance
        # What an operation does to a record, from every state that the module's rules allow and with every value that can be asked. One walk serves
        # several checks, since following the operation is what costs.
        class Steps
          # The records before and after, each a Store, the id, and the inputs by name.
          Step = Data.define(:before, :after, :id, :values)
          # `holds` says whether a Step keeps it, by an evaluator. `premises` are those that it has.
          Check = Data.define(:premises, :holds)
          # What was found of one check. `rests_on` has the module's rules that were taken as true of the state before.
          Found = Data.define(:reasons, :checks_nothing, :rests_on, :paths)

          # Each guarantee of the app is asked by itself, so one of them that is broken doesn't hide a call.
          NONE = Rule.new(sentence: "no rule", condition: ->(*) { true })
          private_constant :NONE

          def initialize(spec, solver)
            @evaluator = Watching.new(spec)
            @solver = solver
            @assumed = {}
          end

          # A Found for each check. What stops the operation, or one of the checks, leaves all of them open: the others weren't asked there.
          def follow(operation, checks)
            tallies = checks.map { |check| Tally.new(@solver, check.premises) }
            # escape: an empty list doesn't say what it will hold.
            rests_on = [] #: Array[Rule]
            count = 0
            statuses(operation).each do |status|
              assumed = assumed(operation, status)
              rests_on |= assumed.rules
              state = Proof::Unknowns.new("state", fields(operation))
              input = Proof::Limited.new("input", operation.input.fields)
              limits = input.limits
              found = walk(operation, checks, status, state, input, assumed)
              count += found.size
              found.each { |path| settle(path.with(conditions: limits + path.conditions), tallies, [state, input], operation, status, assumed) }
            end
            checks.each_with_index.map do |check, at|
              tally = tallies.fetch(at)
              reasons = tally.reasons.uniq
              reasons << "no call got through, so nothing was compared" if reasons.empty? && !tally.seen?
              nothing = reasons.any? ? :untold : tally.checks_nothing(free(operation, check))
              Found.new(reasons:, checks_nothing: nothing, rests_on:, paths: count)
            end
          end

          private

          def creates?(operation) = operation.verb == :creates
          def fields(operation) = creates?(operation) ? [] : operation.aggregate.fields
          def statuses(operation) = creates?(operation) ? [nil] : operation.aggregate.machine&.statuses || [nil]

          def assumed(operation, status)
            return Proof::Assumed::NOTHING if creates?(operation)

            @assumed[[operation.aggregate, status]] ||= Proof::Assumed.of(operation.aggregate, status, @solver)
          end

          # Each path gives nil for a call that is refused, and else what each check says.
          def walk(operation, checks, status, state, input, assumed)
            @evaluator.paths(*state.names, *input.names) do |*integers|
              Proof::Ending.watched do
                Current.judging do
                  known = state.symbolic(integers.first(state.names.size)) or next
                  before = Proof.state(operation.aggregate, known, status) unless creates?(operation)
                  next if before && !assumed.allow?(before)

                  values = input.symbolic(integers.drop(state.names.size)) or next
                  done = Transition.new(operation).judge(before, operation.input.new(**values), only: NONE)
                  next if done.is_a?(Refusal)
                  raise Violation, done.message(operation) if done.is_a?(Transition::Broken)

                  step = step(operation, before, done.after, values)
                  checks.map { |check| said(check, step) }
                end
              end
            end
          end

          def step(operation, before, after, values)
            id = Internal.id(operation.aggregate, "own")
            was = before ? Evaluator::Store.new({ id => Said.record(before) }) : Evaluator::Store.new({}, missing: [id])
            Step.new(before: was, after: Evaluator::Store.new({ id => Said.record(after) }), id:, values:)
          end

          # Whether it holds, and the premises on the way. Or the error of a check that has no value there, which says nothing of the others.
          def said(check, step)
            @evaluator.watch do
              holds = Evaluator::Values.truth(check.holds.call(@evaluator, step))
              [holds, @evaluator.asked.uniq, @evaluator.met.uniq]
            rescue Evaluator::Unevaluated => e
              e
            end
          end

          def settle(path, tallies, unknowns, operation, status, assumed)
            outcome = path.outcome
            return tallies.each { |tally| tally.stop(path, outcome) } unless outcome.is_a?(Prover::Returned)

            tallies.zip(Tally.held(outcome).to_a).each do |tally, said|
              next unless said
              next tally.stop(path, Prover::Raised.new(said, nil)) if said.is_a?(Evaluator::Unevaluated)

              tally.add(path, unknowns, said.fetch(0), said.fetch(1), said.fetch(2)) do |model|
                [["an accepted call breaks it, #{Said.values(model)}", *("in the status #{status}" if status)].join(", ") + (creates?(operation) ? "" : ". No run is known to reach it"), *Said.left_out(assumed)]
              end
            end
          end

          # Any record before, any after and any input, whatever the operation does and whatever the limits.
          def free(operation, check)
            kind = operation.aggregate
            all = kind.machine&.statuses || [nil]
            before = Proof::Limited.new("before", fields(operation))
            after = Proof::Limited.new("after", kind.fields)
            input = Proof::Limited.new("input", operation.input.fields)
            unknowns = [before, after, input]
            limits = unknowns.flat_map { |one| one.limits(declared: false) }
            statuses(operation).product(all).lazy.map do |from, to|
              paths = @evaluator.paths(*unknowns.flat_map(&:names)) do |*integers|
                was, now, asked = unknowns.map { |one| one.symbolic(integers.shift(one.names.size)) || raise(ArgumentError, "a value outside its limits") }
                state = Proof.state(kind, was || {}, from) unless creates?(operation)
                found = said(check, step(operation, state, Proof.state(kind, now || {}, to), asked || {}))
                found.is_a?(Evaluator::Unevaluated) ? raise(found) : found
              end
              [paths, limits, unknowns]
            end
          end
        end
      end
    end
  end
end
