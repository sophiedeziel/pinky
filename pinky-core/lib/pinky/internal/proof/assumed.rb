# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # The invariants that the proof assumes of the state before. One that the prover can't follow isn't assumed: every
      # state is then tried, also those that it excludes. That can never prove more. `left_out` says why, by rule.
      Assumed = Data.define(:rules, :left_out) do
        # @implements Assumed

        # Whether a state satisfies the invariants that are assumed. Production stores no state for which one fails, whether
        # it gives false or raises.
        # A stack that is full may say nothing about real values, so it goes on to the walk.
        def allow?(state)
          Current.judging { rules.all? { |rule| rule.holds?(state) } }
        rescue SystemStackError
          raise
        rescue Violation, Run::Failure
          false
        end

        # The same for a real state, whatever its rules do.
        def really_allow?(state)
          allow?(state)
        rescue SystemStackError
          false
        end

        # Why nothing can be concluded from a state that breaks an invariant left out, or nil.
        def excluded(state) = left_out.find { |rule, _| !Assumed.new(rules: [rule], left_out: {}).really_allow?(state) }&.last
      end

      class Assumed
        NOTHING = new(rules: [], left_out: {})

        def self.of(aggregate, status, solver)
          unknowns = Unknowns.new("state", aggregate.fields)
          left_out = aggregate.invariants.to_h { |rule| [rule, gap(aggregate, unknowns, rule, status, solver)] }.compact
          new(rules: aggregate.invariants - left_out.keys, left_out:)
        end

        def self.gap(aggregate, unknowns, rule, status, solver)
          paths = Prover::Exploration.paths(*unknowns.names) do |*integers|
            values = unknowns.symbolic(integers)
            values && Ending.watched { new(rules: [rule], left_out: {}).allow?(Proof.state(aggregate, values, status)) }
          end
          paths.each do |path|
            outcome = path.outcome
            return outcome if outcome.is_a?(Prover::NoTranslation) && !solver.ask(path.conditions, path.unknowns).is_a?(Prover::Unsatisfiable)
          end
          nil
        end
        private_class_method :gap
      end

      # The state with these fields in this status. It is made without the aggregate's own code: that a state can't be
      # built doesn't show that production has none.
      def self.state(aggregate, values, status)
        state = aggregate.allocate
        values.each { |name, value| state.instance_variable_set(:"@#{name}", String === value ? Value.plain(value) : value) }
        machine = aggregate.machine
        state.instance_variable_set(:"@#{machine.name}", status) if machine
        state.freeze
      end
    end
  end
end
