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

      # What was running when the call raised (FlowRun#playing).
      def playing = @run.playing

      # The block, if any, is given the ids of the aggregates that an accepted call created, in the order of the parts, for
      # a replay (#164). A store may run the call again, and the block with it: the last ids are those kept, and only when
      # the answer is ok.
      def run(values, unnamed = [])
        return Answer.new(refusal: Input.refusal(Call.name_inputs(@flow.plan.input.fields.first&.name))) if unnamed.any?

        input = @flow.plan.input.judge(values)
        return Answer.new(refusal: input) if input.is_a?(Refusal)

        Current.transaction(@store) do |transaction|
          outcome = @run.run(transaction, input)
          next Answer.new(refusal: outcome.named) if outcome.is_a?(FlowRun::Refused)

          yield outcome.created if block_given?
          Answer.new(value: outcome.value)
        end
      end
    end
  end
end
