# frozen_string_literal: true

require_relative "tally"
require_relative "watching"

module Pinky
  module Internal
    module TLA
      module Conformance
        # What an operation does to a record, from every state that the module's rules allow and with every value that can be asked. Following the
        # operation is what costs, so everything that is asked of it is asked first, and then one walk serves it all.
        #
        #   steps.ask(operation, check) # for each check
        #   steps.follow                # then each check's tally has what was found
        class Steps
          # The records before and after, each a Store, the id, and the inputs by name.
          Step = Data.define(:before, :after, :id, :values)
          # `holds` says whether a Step keeps it, by an evaluator, and `tally` gets what is found.
          Check = Data.define(:tally, :holds)

          # Each guarantee of the app is asked by itself, so one of them that is broken doesn't hide a call.
          NONE = Rule.new(sentence: "no rule", condition: ->(*) { true })
          private_constant :NONE

          def initialize(spec, solver)
            @evaluator = Watching.new(spec)
            @solver = solver
            @assumed = {}
            @asked = {}
            @paths = {}
          end

          def ask(operation, check) = (@asked[operation] ||= []) << check

          # Follows each operation that something was asked of.
          def follow
            @asked.each do |operation, checks|
              @paths[operation] = statuses(operation).sum { |status| follow_from(operation, checks, status) }
            end
          end

          # How many paths an operation had.
          def paths(operation) = @paths.fetch(operation)

          # What the module's rules say of a record, worked out once. An operation that creates starts from nothing.
          def assumed(kind, status) = @assumed[[kind, status]] ||= Proof::Assumed.of(kind, status, @solver)

          # The module's rules that are taken as true of the records of this aggregate. Before a creation there is none.
          def rests_on(kind, created: false) = all(kind).flat_map { |status| created ? [] : assumed(kind, status).rules }.uniq

          # Asks a check of each record that a step leaves as it is, and says how many paths that had.
          def leave(kind, check)
            all(kind).sum do |status|
              assumed = assumed(kind, status)
              state = Proof::Unknowns.new("state", kind.fields)
              paths = walk([state]) do |known|
                record = Proof.state(kind, known, status)
                [said(check, step(kind, record, record, {}))] if assumed.allow?(record)
              end
              paths.each { |path| settle(path, [check], [state], "a step that leaves this #{Export::Names.short(kind)} as it is breaks it", status, assumed) }
              paths.size
            end
          end

          # Why a check checks nothing, or nil. It is asked of any record before, any after and any input, whatever the code does and whatever the
          # limits are. Before a creation there is no record.
          def checks_nothing(kind, check, inputs: [], created: false)
            before = Proof::Limited.new("before", created ? [] : kind.fields)
            unknowns = [before, Proof::Limited.new("after", kind.fields), Proof::Limited.new("input", inputs)]
            limits = unknowns.flat_map { |one| one.limits(declared: false) }
            check.tally.checks_nothing((created ? [nil] : all(kind)).product(all(kind)).lazy.map do |from, to|
              paths = walk(unknowns) { |was, now, asked| said(check, step(kind, created ? nil : Proof.state(kind, was, from), Proof.state(kind, now, to), asked)) }
              [paths, limits, unknowns]
            end)
          end

          private

          def creates?(operation) = operation.verb == :creates
          def all(kind) = kind.machine&.statuses || [nil]
          def statuses(operation) = creates?(operation) ? [nil] : all(operation.aggregate)

          # On one path, the checks share its conditions and how it ends. So what is found together counts only when nothing went wrong for any of
          # them: no error, nothing that Pinky can't follow, and no question that Z3 leaves open. Otherwise each is asked by itself, and says
          # what it would without the others.
          def follow_from(operation, checks, status)
            kind = operation.aggregate
            assumed = creates?(operation) ? Proof::Assumed::NOTHING : assumed(kind, status)
            state = Proof::Unknowns.new("state", creates?(operation) ? [] : kind.fields)
            input = Proof::Limited.new("input", operation.input.fields)
            limits = input.limits
            paths = walk([state, input]) { |known, values| call(operation, checks, status, assumed, known, values) }
            what = "an accepted call of #{operation} breaks it"
            tried = checks.size > 1 ? checks.map { |check| check.with(tally: check.tally.dup) } : checks
            paths.each { |path| settle(path.with(conditions: limits + path.conditions), tried, [state, input], what, status, assumed) }
            return paths.size if checks.size == 1
            return paths.size + checks.sum { |one| follow_from(operation, [one], status) } if tried.any? { |check| check.tally.trouble? }

            checks.zip(tried) { |check, one| check.tally.take(one.tally) if one }
            paths.size
          end

          # The paths of the block, which is given the values of each of the unknowns. It isn't asked for values outside their limits.
          def walk(unknowns)
            @evaluator.paths(*unknowns.flat_map(&:names)) do |*integers|
              Proof::Ending.watched do
                Current.judging do
                  values = unknowns.map { |one| one.symbolic(integers.shift(one.names.size)) }
                  yield(*values) if values.all?
                end
              end
            end
          end

          # What each check says of an accepted call, or nil for one that is refused.
          def call(operation, checks, status, assumed, known, values)
            before = Proof.state(operation.aggregate, known, status) unless creates?(operation)
            return if before && !assumed.allow?(before)

            done = Transition.new(operation).judge(before, operation.input.new(**values), only: NONE)
            return if done.is_a?(Refusal)
            raise Violation, done.message(operation) if done.is_a?(Transition::Broken)

            step = step(operation.aggregate, before, done.after, values)
            checks.map { |check| said(check, step) }
          end

          def step(kind, before, after, values)
            id = Internal.id(kind, "own")
            was = before ? Evaluator::Store.new({ id => Said.record(before) }) : Evaluator::Store.new({}, missing: [id])
            Step.new(before: was, after: Evaluator::Store.new({ id => Said.record(after) }), id:, values:)
          end

          # Whether it holds, and the premises on the way.
          def said(check, step)
            @evaluator.watch do
              holds = Evaluator::Values.truth(check.holds.call(@evaluator, step))
              [holds, @evaluator.asked.uniq, @evaluator.met.uniq]
            end
          end

          # `what` says what breaks a check. Only a call that starts from nothing is known to be a run.
          def settle(path, checks, unknowns, what, status, assumed)
            outcome = path.outcome
            return checks.each { |check| check.tally.stop(path, outcome) } unless outcome.is_a?(Prover::Returned)

            checks.zip(Tally.held(outcome).to_a).each do |check, said|
              next unless said

              check.tally.add(path, unknowns, said.fetch(0), said.fetch(1), said.fetch(2)) do |model|
                shown = ["#{what}, #{Said.values(model)}", *("in the status #{status}" if status)].join(", ")
                [assumed.equal?(Proof::Assumed::NOTHING) ? shown : "#{shown}. No run is known to reach it", *Said.left_out(assumed)]
              end
            end
          end
        end
      end
    end
  end
end
