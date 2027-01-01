# frozen_string_literal: true

require_relative "stored"
require_relative "tally"
require_relative "tries"
require_relative "watching"

module Pinky
  module Internal
    module TLA
      module Conformance
        # What an operation does to a record, from every state that the module's rules allow and with every value that can be asked. Following the
        # operation is what costs. So it is followed once, with nothing asked of it, and what it leaves is kept (Stored). Its many paths leave few
        # different states, and each check is asked of each of those in a walk of its own. So no check has a part in what another one says.
        #
        #   steps.ask(operation, check) # for each check
        #   steps.follow                # then each check's tally has what was found
        class Steps
          # The records before and after, each a Store, the id, and the inputs by name.
          Step = Data.define(:before, :after, :id, :values)
          # `holds` says whether a Step keeps it, by an evaluator, and `tally` gets what is found.
          Check = Data.define(:tally, :holds)
          # What real calls show of a check: how far they went (Tries::Bound), what breaks it, and a run that leads to the first of those. With no
          # Bound, no search reached a state, so no call was made.
          Searched = Data.define(:searched, :reasons, :run) do
            # @implements Searched

            # Both together, from the states of the same search.
            def +(other)
              mine = searched or return self
              theirs = other.searched or return other
              searched = Tries::Bound.new(tried: mine.tried + theirs.tried, calls: mine.calls + theirs.calls, compared: mine.compared + theirs.compared, search: mine.search)
              Searched.new(searched:, reasons: (reasons + other.reasons).uniq, run: run || other.run)
            end
          end

          # Each guarantee of the app is asked by itself, so one of them that is broken doesn't hide a call.
          NONE = Rule.new(sentence: "no rule", condition: ->(*) { true })
          private_constant :NONE

          # With `tries`, `search` can compare what the prover can't follow by real calls.
          def initialize(spec, solver, tries: nil)
            @evaluator = Watching.new(spec)
            @solver = solver
            @tries = tries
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
                said(check, step(kind, record, record, {})) if assumed.allow?(record)
              end
              paths.each { |path| settle(path, check, [state], "a step that leaves this #{Export::Names.short(kind)} as it is breaks it", status, assumed) }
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

          # A check compared by real calls of these operations, which change records of this kind, from the states that a search reached. A rule
          # about a step (`leave`) is also asked of each of those records left as it is. Nil without real calls, or when Pinky can't evaluate the
          # spec for real values either: then nothing was compared. Without a search, a Searched with no Bound.
          def search(kind, operations, check, leave: false)
            tries = @tries or return
            return Searched.new(searched: nil, reasons: [], run: nil) unless tries.searched?

            own = Internal.id(kind, "own")
            # escape: an empty hash doesn't say what it will hold.
            found = {} #: Hash[String, [String, Run?]]
            bounds = Proof::Ending.refused do
              tries.states(kind, own).each { |state| real(check, found, "a step that leaves this #{Export::Names.short(kind)} as it is breaks it", step(kind, state, state, {}), state, {}, nil) } if leave
              operations.map do |operation|
                tries.each(operation, own:, elsewhere: nil, other: nil, past: []) do |try|
                  after = called(operation, try, found) or next false
                  real(check, found, "an accepted call of #{operation} breaks it", step(kind, try.state, after, try.values), try.state, try.values, try.run)
                  true
                end
              end
            end
            first = bounds.first or return
            searched = Tries::Bound.new(tried: bounds.sum(&:tried), calls: bounds.sum(&:calls), compared: bounds.sum(&:compared), search: first.search)
            Searched.new(searched:, reasons: found.values.map(&:first), run: found.values.filter_map(&:last).first)
          rescue Evaluator::Unfollowed
            nil
          end

          private

          # The state after a real call that is accepted, as the walk judges it. Nil for one that is refused. What the code raises is kept in `found`.
          def called(operation, try, found)
            values = try.values
            return unless Attempt.new(operation).fits?(creates?(operation) ? values : { operation.id_name => try.id, **values })

            done = Current.judging { Transition.new(operation).judge(try.state, operation.input.new(**values), only: NONE) }
            return if done.is_a?(Refusal)
            raise Violation, done.message(operation) if done.is_a?(Transition::Broken)

            done.after
          rescue Evaluator::Unfollowed
            raise
          rescue Violation, Run::Failure => e
            found[Said.outcome(Prover::Raised.new(e, nil))] ||= [Said.outcome(Prover::Raised.new(e, nil)), try.run]
            nil
          end

          # What a check says of one real step. `what` says what breaks it, and the values that break it follow.
          def real(check, found, what, step, before, values, run)
            holds, asked, met = Current.judging { said(check, step) }
            check.tally.heard(asked, met)
            found[what] ||= ["#{what}, #{example(before, values)}", run] unless holds
          rescue Evaluator::Unfollowed
            raise
          rescue Evaluator::Unevaluated, Evaluator::Values::Unclear => e
            reason = Said.outcome(Prover::Raised.new(e, nil))
            found[reason] ||= ["#{reason}, #{example(before, values)}", run]
          end

          # The values of a real step, as a walk names them.
          def example(before, values)
            machine = before&.class&.machine
            fields = before&.then { |state| Said.record(state).pairs.filter_map { |name, value| "state #{name} #{shown(value)}" unless name == machine&.name&.name } }
            said = [*fields.to_a, *values.map { |name, value| "input #{name} #{shown(value)}" }]
            status = machine.status_of(before) if before && machine
            [said.empty? ? "for any call" : "for example with #{said.join(", ")}", *("in the status #{status}" if status)].join(", ")
          end

          # A text in quotes, and an id by what it is.
          def shown(value)
            case value
            when String then value.inspect
            when Id then "an id"
            else value.to_s
            end
          end

          def creates?(operation) = operation.verb == :creates
          def all(kind) = kind.machine&.statuses || [nil]
          def statuses(operation) = creates?(operation) ? [nil] : all(operation.aggregate)

          def follow_from(operation, checks, status)
            kind = operation.aggregate
            assumed = creates?(operation) ? Proof::Assumed::NOTHING : assumed(kind, status)
            state = Proof::Unknowns.new("state", creates?(operation) ? [] : kind.fields)
            input = Proof::Limited.new("input", operation.input.fields)
            limits = input.limits
            paths = walk([state, input]) { |before, values, known| accepted(operation, status, assumed, before, values)&.then { |after| [after, known] } }
            paths = paths.map { |path| path.with(conditions: limits + path.conditions) }
            left = paths.group_by { |path| stored(operation, path.outcome) }
            left.each do |stored, same|
              next unless stored
              next stop(same, stored, checks) unless stored.is_a?(Stored)

              checks.each { |check| judge(operation, check, stored, same, [state, input], status, assumed) }
            end
            paths.size
          end

          # What a path leaves: a Stored, nil for a call that is refused, or an outcome that says why nobody can tell.
          def stored(operation, outcome)
            return outcome unless outcome.is_a?(Prover::Returned)

            after, known = Tally.held(outcome)
            Stored.of(after, known) if after
          rescue Stored::Unkept => e
            Prover::NoTranslation.new(reason: e.message, location: operation.to_s)
          end

          # Z3 is asked once for all the checks whether some call gets there.
          def stop(paths, outcome, checks)
            possible = paths.find { |path| !@solver.ask(path.conditions, path.unknowns).is_a?(Prover::Unsatisfiable) } or return
            checks.each { |check| check.tally.stop(possible, outcome) }
          end

          # One check of one state that the operation leaves, on each of the paths that leave it. The walk of the check alone says what it comes to
          # for any values, and the conditions of both together say which values those are.
          def judge(operation, check, stored, same, unknowns, status, assumed)
            kind = operation.aggregate
            free = [Proof::Limited.new("state", creates?(operation) ? [] : kind.fields), Proof::Limited.new("input", operation.input.fields)]
            ways = walk(free) { |before, values, known| said(check, step(kind, creates?(operation) ? nil : Proof.state(kind, before, status), stored.again(known), values)) }
            kept, wrong = ways.partition { |way| way.outcome.is_a?(Prover::Returned) && Tally.held(way.outcome).fetch(0) }
            what = "an accepted call of #{operation} breaks it"
            breaks = check.tally.breaks
            same.each do |path|
              kept = kept.select { |way| news?(check, way.outcome) }
              [kept, wrong].each do |some|
                next if some.empty? || none?(path, some)

                some.each { |way| settle(path.with(conditions: path.conditions + way.conditions, outcome: way.outcome), check, unknowns, what, status, assumed) }
              end
              # One example is enough of what breaks it.
              wrong = wrong.reject { |way| way.outcome.is_a?(Prover::Returned) } if check.tally.breaks > breaks
            end
          end

          # Whether a way on which the check holds would say anything new.
          def news?(check, outcome)
            return true unless outcome.is_a?(Prover::Returned)

            _, asked, met = Tally.held(outcome)
            check.tally.news?(asked, met)
          end

          # Whether Z3 rules out all these ways at once on this path. It saves asking for each, and says nothing else.
          def none?(path, ways)
            return false if ways.size == 1 || ways.any? { |way| way.conditions.empty? }

            any = Prover::Term.apply(:or, *ways.map { |way| way.conditions.size == 1 ? way.conditions.fetch(0) : Prover::Term.apply(:and, *way.conditions) })
            @solver.ask([*path.conditions, any], path.unknowns).is_a?(Prover::Unsatisfiable)
          end

          # The paths of the block, which is given the values of each of the unknowns, and then all the unknown integers by name. It isn't asked for
          # values outside their limits.
          def walk(unknowns)
            @evaluator.paths(*unknowns.flat_map(&:names)) do |*integers|
              Proof::Ending.watched do
                Current.judging do
                  known = unknowns.flat_map(&:names).zip(integers).to_h
                  values = unknowns.map { |one| one.symbolic(integers.shift(one.names.size)) }
                  yield(*values, known) if values.all?
                end
              end
            end
          end

          # The state after an accepted call, or nil for one that is refused.
          def accepted(operation, status, assumed, known, values)
            before = Proof.state(operation.aggregate, known, status) unless creates?(operation)
            return if before && !assumed.allow?(before)

            done = Transition.new(operation).judge(before, operation.input.new(**values), only: NONE)
            return if done.is_a?(Refusal)
            raise Violation, done.message(operation) if done.is_a?(Transition::Broken)

            done.after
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

          # What one path says of a check. `what` says what breaks it. Only a call that starts from nothing is known to be a run.
          def settle(path, check, unknowns, what, status, assumed)
            outcome = path.outcome
            return check.tally.stop(path, outcome) unless outcome.is_a?(Prover::Returned)

            said = Tally.held(outcome) or return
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
