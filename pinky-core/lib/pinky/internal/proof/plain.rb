# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Plays one step as plain Ruby, with real values, to see whether it goes wrong as the prover said.
      module Plain
        # What a run says when the creation fails with this input, or nil when it doesn't. It names the first rule that
        # breaks.
        def self.failure(operation, input)
          Current.judging { Transition.new(operation).run(nil, operation.input.new(**input)) }
          nil
        rescue Violation => e
          e.message
        rescue Run::Failure => e
          Run.error(e).message
        end

        # The PastLimit of the state after, when this step can't be built for one, or nil.
        def self.past_limit(operation, before, input)
          Current.judging { Transition.new(operation).judge(before, operation.input.new(**input)) }
          nil
        rescue Transition::StatePastLimit => e
          e
        rescue Violation, Run::Failure
          nil
        end

        # Why the step goes wrong, as a sentence with a next step, or nil when it doesn't.
        def self.problem(operation, rule, before, input)
          outcome = Current.judging { Transition.new(operation).judge(before, operation.input.new(**input), only: rule) }
          outcome.message(operation) if outcome.is_a?(Transition::Broken) && outcome.rule.equal?(rule)
        rescue Violation => e
          e.message
        rescue Run::Failure => e
          "#{operation} raised #{e.class}: #{e.message}.\nNext: correct the code, or refuse this call with a guard."
        end
      end
    end
  end
end
