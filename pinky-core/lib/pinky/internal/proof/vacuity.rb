# frozen_string_literal: true

require_relative "../vacuous"

module Pinky
  module Internal
    class Proof
      # The checks that check nothing which the solver can show (RFC 0007, "Checks that check nothing", #26). A finding
      # is made only when no values at all could take another path: what the prover can't follow gives none.
      #
      # It runs the app's code, so it is called inside Ending.refused, as the proof is.
      class Vacuity
        # How long the app's code may run to show that one guard can refuse. Without the guard it gets values that it was
        # never written for, and may not end: then nothing is shown, and the finding stays.
        GUARD_SECONDS = 5
        # The longest text made to show that a rule can be false, when no shorter one does: an app may cap a text high.
        LONGEST_SHOWN = 10_000_000
        # How many times Z3 is asked again, each time without a kind of text that no real one has (#173).
        ASKED_AGAIN = 8

        def initialize(solver)
          @solver = solver
          @assumed = {}
        end

        # No call gets past the guards of an operation that creates or changes, so its postconditions hold of nothing
        # (RFC 0007, "Checks that check nothing", #26). An operation that changes may have no written guard: then no state
        # that the invariants allow is in a status the operation may start from.
        def never_passes(operation)
          guards = operation.guards
          aggregate = operation.aggregate
          creates = operation.verb == :creates
          return [] if (creates && guards.empty?) || operation.verb == :reads || (!creates && own_making?(aggregate))

          machine = aggregate.machine
          statuses = machine && !creates ? machine.statuses_for(operation.emits) : [nil]
          # No status lets the operation in: that is the machine's doing, not the guards'.
          return [] if statuses.empty?

          state = Limited.new("state", creates ? [] : aggregate.fields)
          input = Limited.new("input", operation.input.fields)
          shown = statuses.all? do |status|
            assumed = creates ? Assumed::NOTHING : assumed(aggregate, status)
            always?(false, state, input) do |fields, values|
              before = Proof.state(aggregate, fields, status) unless creates
              next false if before && !assumed.allow?(before)

              given = [before, operation.input.new(**values)].compact
              guards.all? { |guard| guard.holds?(*given) }
            end
          end
          return [] unless shown

          past = guards.empty? ? "starts from a state that the invariants allow" : "gets past #{sentences(guards)}"
          [finding(:never_passes, operation, (guards.first if guards.size == 1),
                   "no call of #{operation} #{past}, so its postconditions hold of nothing.",
                   "correct the guards, or an invariant that they contradict, or remove the operation.")]
        end

        # Whether this guard is shown to keep the step right: there is a state that the invariants allow and an input that
        # get past every other guard, that this one refuses, and with which the step would break an invariant, a
        # postcondition of the operation or its machine, or fail, as past a field's limit. Such a guard can refuse, whatever
        # values the search tried (#26). The solver finds the state and the input, and plain Ruby confirms them. A flow's rule
        # isn't one of them: the prover has no model of a flow yet.
        def keeps_a_rule?(operation, guard)
          aggregate = operation.aggregate
          creates = operation.verb == :creates
          return false if operation.verb == :reads || (!creates && own_making?(aggregate))

          state = Limited.new("state", creates ? [] : aggregate.fields)
          input = Limited.new("input", operation.input.fields)
          # One walk for each rule, as in the induction, so that one the prover can't follow hides no other. With none, the
          # step can still fail.
          rules = [*aggregate.invariants, *operation.postconditions, aggregate.machine].compact
          walks = rules.empty? ? [nil] : rules
          deadline = now + GUARD_SECONDS
          (creates ? [nil] : statuses(aggregate)).any? do |status|
            assumed = creates ? Assumed::NOTHING : assumed(aggregate, status)
            walks.any? { |rule| refuses_a_wrong_step?(operation, guard, rule, status, assumed, state, input, deadline) }
          end
        end

        # An invariant that is true whatever the state, so it protects nothing (RFC 0007, "Checks that check nothing",
        # #26). No invariant is assumed.
        def true_invariants(aggregate)
          return [] if own_making?(aggregate)

          state = Limited.new("state", aggregate.fields)
          rules = aggregate.invariants.select do |rule|
            statuses(aggregate).all? do |status|
              always?(true, state) { |fields| rule.holds?(Proof.state(aggregate, fields, status)) }
            end
          end
          rules.map { |rule| true_of(aggregate, rule, "whatever the state") }
        end

        # Whether an invariant that is true whatever the state is so because of the fields' min: and max:: without them,
        # there is a state for which plain Ruby finds it false. That state has to be shown. A rule that the solver can't
        # settle without the limits, or that fails there in another way, isn't taken to restate them.
        def restates_limits?(aggregate, rule)
          state = Limited.new("state", aggregate.fields)
          statuses(aggregate).any? do |status|
            paths([state]) { |fields| rule.holds?(Proof.state(aggregate, fields, status)) }.any? do |path|
              outcome = path.outcome
              next false unless outcome.is_a?(Prover::Returned) && false.equal?(outcome.value)

              answer = @solver.ask(state.limits(declared: false) + state.short + path.conditions, path.unknowns)
              next false unless answer.is_a?(Prover::Satisfiable)

              fields = state.plain(answer.model, [], path.conditions)
              timed([fields]) { really_false? { rule.holds?(Proof.state(aggregate, fields, status)) } }
            end
          end
        end

        # Whether such an invariant is shown to be true without the limits too, so that they have nothing to do with it.
        # When neither this nor restates_limits? holds, the prover can't tell.
        def true_without_limits?(aggregate, rule)
          state = Limited.new("state", aggregate.fields)
          statuses(aggregate).all? do |status|
            always?(true, state, declared: false) { |fields| rule.holds?(Proof.state(aggregate, fields, status)) }
          end
        end

        # A postcondition that is true whatever the operation does, so it protects nothing (RFC 0007, "Checks that check
        # nothing", #26). The state before, the state after and the input have nothing to do with each other, so that
        # whatever decide and evolve do is among them.
        def true_postconditions(operation)
          aggregate = operation.aggregate
          return [] if own_making?(aggregate)

          creates = operation.verb == :creates
          old = Limited.new("before", creates ? [] : aggregate.fields)
          new = Limited.new("after", aggregate.fields)
          input = Limited.new("input", operation.input.fields)
          pairs = pairs(operation)
          rules = operation.postconditions.select do |rule|
            pairs.all? do |from, to|
              always?(true, old, new, input) do |was, is, values|
                before = Proof.state(aggregate, was, from) unless creates
                rule.holds?(*[before, Proof.state(aggregate, is, to), operation.input.new(**values)].compact)
              end
            end
          end
          whatever = "whatever the state before, the state after and the input"
          # Fewer pairs than every one: the machine rules out the others, and the reader must know that it was assumed.
          moves = pairs.size < (creates ? 1 : statuses(aggregate).size) * statuses(aggregate).size
          whatever += ", in each move that its machine allows" if moves
          rules.map { |rule| true_of(operation, rule, whatever, said: moves ? "the fields' limits or the machine" : "the fields' limits") }
        end

        # Whether something shows that the rule can be false: plain Ruby gives false with sample values, or else with ones
        # that the solver finds. That no finding calls a rule true whatever happens isn't enough, since a walk that the
        # prover can't follow gives none. `on` is what declares the rule: an aggregate, or an operation. It is :shown,
        # :not_found, or :out_of_time when samples were left untried, so that a less loaded machine may find one.
        def falsified(on, rule)
          if on < Aggregate
            own_making?(on) ? :not_found : invariant_falsified(on, rule)
          elsif on < Operation
            own_making?(on.aggregate) ? :not_found : postcondition_falsified(on, rule)
          else
            :not_found
          end
        end

        # The invariants of an aggregate allow no state at all, so everything can be proved from them (RFC 0007, "Checks
        # that check nothing", #26). One invariant that no state keeps contradicts itself. They are the invariants that the
        # proof assumes in each status: one that the prover can't follow is left out there, and must be here too, or it
        # would hide the others.
        def contradictory(aggregate)
          return [] if aggregate.invariants.empty? || own_making?(aggregate)

          state = Limited.new("state", aggregate.fields)
          shown = statuses(aggregate).all? do |status|
            assumed = assumed(aggregate, status)
            assumed.rules.any? && always?(false, state) { |fields| assumed.allow?(Proof.state(aggregate, fields, status)) }
          end
          return [] unless shown

          rules = statuses(aggregate).flat_map { |status| assumed(aggregate, status).rules }.uniq
          [finding(:contradictory, aggregate, nil, "no state of #{aggregate} keeps #{sentences(rules)}.",
                   "correct or remove #{rules.size == 1 ? "it" : "one of them"}.")]
        end

        # What the block gives, or nil when it takes longer than one guard may.
        def in_guard_time(&) = in_time(now + GUARD_SECONDS, &)

        private

        def invariant_falsified(aggregate, rule)
          state = Limited.new("state", aggregate.fields)
          statuses = statuses(aggregate)
          holds = proc { |status, fields| rule.holds?(Proof.state(aggregate, fields, status)) }
          solved = lambda do
            statuses.any? { |status| fails_for_some?(state) { |fields| holds.call(status, fields) } }
          end
          by_turns([aggregate.fields], solved) { |fields| statuses.any? { |status| really_false? { holds.call(status, fields) } } }
        end

        def postcondition_falsified(operation, rule)
          aggregate = operation.aggregate
          creates = operation.verb == :creates
          before = creates ? aggregate.fields.take(0) : aggregate.fields
          pairs = pairs(operation)
          holds = proc do |from, to, was, is, values|
            old = Proof.state(aggregate, was, from) unless creates
            rule.holds?(*[old, Proof.state(aggregate, is, to), operation.input.new(**values)].compact)
          end
          unknowns = [Limited.new("before", before), Limited.new("after", aggregate.fields), Limited.new("input", operation.input.fields)]
          solved = lambda do
            pairs.any? { |from, to| fails_for_some?(*unknowns) { |was, is, values| holds.call(from, to, was, is, values) } }
          end
          by_turns([before, aggregate.fields, operation.input.fields], solved) do |was, is, values|
            pairs.any? { |from, to| really_false? { holds.call(from, to, was, is, values) } }
          end
        end

        # A few small samples, then the solver, then the other samples: each finds what the one before is slow at or can't.
        def by_turns(lists, solved, &false_for)
          first = sampled(lists, small: true, &false_for)
          return :shown if first == :shown || solved.call

          rest = sampled(lists, small: false, &false_for)
          rest == :shown || first == :not_found ? rest : first
        end

        def sampled(lists, small:)
          deadline = now + GUARD_SECONDS
          in_time(deadline) do
            shown = false
            Samples.each(*lists, small:) { |*values| break if (shown = yield(*values)) }
            shown ? :shown : :not_found
          end || :out_of_time
        end

        # Whether the solver finds values with which the code gives false, and plain Ruby agrees: what it says of a text
        # may be true of no real one.
        def fails_for_some?(*unknowns, &code)
          limits = unknowns.flat_map(&:limits)
          paths(unknowns, &code).any? do |path|
            outcome = path.outcome
            next false unless outcome.is_a?(Prover::Returned) && false.equal?(outcome.value)

            [Unknowns::LONGEST, LONGEST_SHOWN].any? do |longest|
              answer = @solver.ask(limits + unknowns.flat_map { |one| one.short(longest) } + path.conditions, path.unknowns)
              next false unless answer.is_a?(Prover::Satisfiable)

              values = unknowns.map { |one| one.plain(answer.model, [], path.conditions) }
              timed(values) { really_false? { yield(*values) } }
            end
          end
        end

        # Whether it is shown that the code gives `answer` for every value that these unknowns may have. It runs once for
        # each path, and a path that ends otherwise, or that can't be followed, must be one that no values take.
        def always?(answer, *unknowns, declared: true, &code)
          limits = unknowns.flat_map { |one| one.limits(declared:) }
          paths(unknowns, &code).all? do |path|
            outcome = path.outcome
            next true if outcome.is_a?(Prover::Returned) && answer.equal?(outcome.value)

            none_real?(limits + path.conditions, path, unknowns)
          end
        end

        # Whether no real values meet these conditions. Z3 may find values with a text that no real one has: then that kind
        # of text is left out, and it is asked again, a few times at most (#173).
        def none_real?(conditions, path, unknowns)
          ASKED_AGAIN.times do
            answer = @solver.ask(conditions, path.unknowns)
            return answer.is_a?(Prover::Unsatisfiable) unless answer.is_a?(Prover::Satisfiable)

            unreal = unknowns.lazy.filter_map { |one| one.unreal(answer.model, path.conditions) }.first or return false
            conditions += [unreal]
          end
          false
        end

        # One rule, from one status. Each path on which something goes wrong is asked for values, and they are then played
        # as plain Ruby. A path that the prover couldn't follow to its end is left, and shows nothing.
        def refuses_a_wrong_step?(operation, guard, rule, status, assumed, state, input, deadline)
          creates = operation.verb == :creates
          # Only what the solver is asked comes back from the child, and a walk's stop isn't noted (Solver#unnoted).
          # escape: what comes back from the child is the pair that the block gives, or nil.
          found, unsteady = _ = in_time(deadline) do
            walked = paths([state, input]) do |fields, values|
              before = Proof.state(operation.aggregate, fields, status) unless creates
              next false if before && !assumed.allow?(before)

              wrong_without?(operation, guard, rule, before, operation.input.new(**values))
            end
            wrong = walked.reject do |path|
              outcome = path.outcome
              outcome.is_a?(Prover::NoTranslation) || (outcome.is_a?(Prover::Returned) && false.equal?(outcome.value))
            end
            [wrong.map { |path| path.with(outcome: nil) }, @solver.unsteady]
          end
          @solver.noting(unsteady) if unsteady
          return false unless found

          limits = state.limits + input.limits + state.short + input.short
          found.any? do |path|
            # Out of time, so no values can show anything any more: the solver isn't asked for them.
            next false if now >= deadline

            answer = @solver.ask(limits + path.conditions, path.unknowns)
            next false unless answer.is_a?(Prover::Satisfiable)

            before = Proof.state(operation.aggregate, state.plain(answer.model, [], path.conditions), status) unless creates
            values = input.plain(answer.model, [], path.conditions)
            in_time(deadline) { really_wrong?(operation, guard, rule, before, values) }
          end
        end

        # The app's code given `values`, what Z3 found, on a clock of its own (CallClock, #492). Only once the walks are over.
        def timed(values, &)
          CallClock.open(Induction::PLAYING) { |clock| clock.timed("with #{values.map { |one| Words.new(nil, one).input }.join(" and ")}", &) }
        end

        def really_false?
          Current.judging { !yield }
        rescue Violation, Run::Failure, NoMemoryError, SystemStackError
          false
        end

        # Whether this guard alone refuses, and the step goes wrong without it.
        def wrong_without?(operation, guard, rule, before, input)
          return false unless operation.guards.all? { |one| one.equal?(guard) != one.holds?(*[before, input].compact) }

          Transition.new(operation).unguarded(before, input, only: rule).is_a?(Transition::Broken)
        end

        # The same as plain Ruby, where the code's own failure is the step going wrong. A guard that fails refuses nothing.
        # The state must keep every invariant, also one that the prover can't follow and so doesn't assume: no state that
        # breaks one exists, and a guard that refuses only such states can't refuse.
        def really_wrong?(operation, guard, rule, before, values)
          every = Assumed.new(rules: operation.aggregate.invariants, left_out: {})
          Current.judging do
            next false if before && !every.really_allow?(before)

            input = operation.input.new(**values)
            next false unless operation.guards.all? { |one| one.equal?(guard) != one.holds?(*[before, input].compact) }

            begin
              Transition.new(operation).unguarded(before, input, only: rule).is_a?(Transition::Broken)
            rescue Violation, Run::Failure
              true
            end
          end
        # A value that the solver chose may be larger than the app's code can build from: then nothing is shown.
        rescue Violation, Run::Failure, NoMemoryError, SystemStackError
          false
        end

        # What the block gives, or nil when the deadline passes first. It runs in a child process (Proof.in_time), so it gives
        # back a small answer, and asks the solver nothing.
        def in_time(deadline, &) = Proof.in_time(deadline, &)

        def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)

        # The declared limits go with a walk that stops, also when its caller walks without them: no value past them exists
        # in the app, so a stop that only such a value reaches hides nothing (#261).
        def paths(unknowns)
          @solver.paths(*unknowns.flat_map(&:names), limits: unknowns.flat_map(&:limits)) do |*integers|
            values = unknowns.filter_map { |one| one.symbolic(integers.shift(one.names.size)) }
            Ending.watched { Current.judging { yield(*values) } }
          end
        end

        # A machine says which statuses a state can have. One with no line says none, and a state is still tried: a check
        # of no state would show everything.
        def statuses(aggregate)
          named = aggregate.machine&.statuses.to_a
          named.empty? ? [nil] : named
        end

        def assumed(aggregate, status) = @assumed[[aggregate, status]] ||= Assumed.of(aggregate, status, @solver)

        # The statuses before and after that a step of the operation can have (#195). It starts only in a status where one
        # of its events may happen, and each event that decide gives moves the status by the machine's line: a pair that
        # no step makes can't break a postcondition. A step that changes may decide no event, and one that creates at
        # least one. An operation that emits nothing, as one that reads, keeps every pair, as does an aggregate without a machine.
        def pairs(operation)
          aggregate = operation.aggregate
          creates = operation.verb == :creates
          every = (creates ? [nil] : statuses(aggregate)).product(statuses(aggregate))
          machine = aggregate.machine or return every

          events = operation.emits
          made = (creates ? [nil] : machine.statuses_for(events)).flat_map do |from|
            # escape: an empty list doesn't say what it will hold.
            reached = creates ? [] : [from] #: Array[Symbol?]
            moving = [from]
            until moving.empty?
              status = moving.shift
              machine.moves.each do |move|
                next unless move.from == status && events.include?(move.event)

                to = move.to || status
                next if reached.include?(to)

                reached << to
                moving << to
              end
            end
            reached.map { |to| [from, to] }
          end
          made.empty? ? every : made
        end

        # The states of an aggregate with its own way of making one aren't known, so nothing is shown about them. The
        # proof says which those are, and needs nothing of its own to do so.
        def own_making?(aggregate) = Proof.own_making(aggregate) ? true : false

        def true_of(on, rule, whatever, said: "the fields' limits")
          # It leads with what is wrong: "shown impossible" first reads as good news, that the rule can't break (tickoff).
          Vacuous.new(what: :always_true, on:, subject: rule, evidence: :shown_impossible,
                      message: "protects nothing: the rule #{rule.sentence.inspect} of #{on} is true #{whatever}.\n" \
                               "Next: remove it if #{said} already say so, or correct it.")
        end

        def sentences(declared) = declared.map { |one| one.sentence.inspect }.join(" and ")

        def finding(what, on, subject, problem, next_step)
          Vacuous.new(what:, on:, subject:, evidence: :shown_impossible, message: "shown impossible: #{problem}\nNext: #{next_step}")
        end
      end
    end
  end
end
