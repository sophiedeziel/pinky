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
        # The same unknowns, with the fields' limits given to the solver rather than asked by the code. Asked by the code,
        # each limit is a path of its own, and a large aggregate has a hundred of them in each of its explorations.
        class Limited < Unknowns
          def limits
            @named.flat_map do |name, field|
              unknown = Prover::Term::Unknown.new(name)
              min = field.type == String ? 0 : field.min
              max = field.max
              low = Prover::Term.apply(:<=, Prover::Term::Constant.new(min), unknown) if min
              high = Prover::Term.apply(:<=, unknown, Prover::Term::Constant.new(max)) if max
              [low, high].compact
            end
          end

          private

          def allowed?(_field, _integer) = true
        end
        private_constant :Limited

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
          pairs = (creates ? [nil] : statuses(aggregate)).product(statuses(aggregate))
          rules = operation.postconditions.select do |rule|
            pairs.all? do |from, to|
              always?(true, old, new, input) do |was, is, values|
                before = Proof.state(aggregate, was, from) unless creates
                rule.holds?(*[before, Proof.state(aggregate, is, to), operation.input.new(**values)].compact)
              end
            end
          end
          rules.map { |rule| true_of(operation, rule, "whatever the state before, the state after and the input") }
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

        private

        # Whether it is shown that the code gives `answer` for every value that these unknowns may have. It runs once for
        # each path, and a path that ends otherwise, or that can't be followed, must be one that no values take.
        def always?(answer, *unknowns)
          paths = Prover::Exploration.paths(*unknowns.flat_map(&:names)) do |*integers|
            values = unknowns.filter_map { |one| one.symbolic(integers.shift(one.names.size)) }
            Ending.watched { Current.judging { yield(*values) } }
          end
          limits = unknowns.flat_map(&:limits)
          paths.all? do |path|
            outcome = path.outcome
            next true if outcome.is_a?(Prover::Returned) && answer.equal?(outcome.value)

            @solver.ask(limits + path.conditions, path.unknowns).is_a?(Prover::Unsatisfiable)
          end
        end

        # A machine says which statuses a state can have. One with no line says none, and a state is still tried: a check
        # of no state would show everything.
        def statuses(aggregate)
          named = aggregate.machine&.statuses.to_a
          named.empty? ? [nil] : named
        end

        def assumed(aggregate, status) = @assumed[[aggregate, status]] ||= Assumed.of(aggregate, status, @solver)

        # The states of an aggregate with its own way of making one aren't known, so nothing is shown about them. The
        # proof says which those are, and needs nothing of its own to do so.
        # escape: own_making is private to Proof. It reads nothing of a proof, so an empty one answers.
        def own_making?(aggregate) = Proof.allocate.__send__(:own_making, aggregate) ? true : false

        def true_of(on, rule, whatever)
          finding(:always_true, on, rule, "the rule #{rule.sentence.inspect} of #{on} is true #{whatever}, so it protects nothing.",
                  "remove it if the fields' limits already say so, or correct it.")
        end

        def sentences(declared) = declared.map { |one| one.sentence.inspect }.join(" and ")

        def finding(what, on, subject, problem, next_step)
          Vacuous.new(what:, on:, subject:, evidence: :shown_impossible, message: "shown impossible: #{problem}\nNext: #{next_step}")
        end
      end
    end
  end
end
