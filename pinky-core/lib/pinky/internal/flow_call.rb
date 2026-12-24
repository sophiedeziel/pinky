# frozen_string_literal: true

module Pinky
  module Internal
    # One call of a flow, as one transaction (RFC 0006, "One transaction, one store"). Its input is judged once, at the
    # start. A refused part refuses the whole flow, and nothing any part appended is kept. The refusal is the part's own,
    # and its message names the part.
    class FlowCall
      def initialize(flow, store)
        @run = FlowRun.new(flow)
        @flow = flow
        @store = store
      end

      def run(values, unnamed = [])
        return Answer.new(refusal: Input.refusal(Call.name_inputs(@flow.plan.input.fields.first&.name))) if unnamed.any?

        input = @flow.plan.input.judge(values)
        return Answer.new(refusal: input) if input.is_a?(Refusal)

        Current.transaction(@store) do |transaction|
          outcome = @run.run(transaction, input)
          outcome.is_a?(FlowRun::Refused) ? Answer.new(refusal: refusal(outcome)) : Answer.new(value: outcome.value)
        end
      end

      private

      # The part's refusal, its message prefixed with the part's name: "in AddTask: needs: the task has a title".
      def refusal(refused)
        part = refused.part.name.to_s.split("::").last
        refusal = refused.refusal
        Refusal.new(code: refusal.code, message: "in #{part}: #{refusal.message}", next: refusal.next)
      end
    end
  end
end
