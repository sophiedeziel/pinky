# frozen_string_literal: true

module Pinky
  module Internal
    # One call of an operation, as one transaction. Its events are stored only once every rule has been checked.
    class Call
      def initialize(operation, store)
        @attempt = Attempt.new(operation)
        @operation = operation
        @store = store
      end

      def run(values, unnamed = [])
        return Answer.new(refusal: Input.refusal(name_inputs)) if unnamed.any?

        judged = @attempt.judge(values)
        return Answer.new(refusal: judged) if judged.is_a?(Refusal)

        id, input = judged
        Current.transaction(@store) do |transaction|
          done = @attempt.run(transaction, id, input)
          done.is_a?(Refusal) ? Answer.new(refusal: done) : Answer.new(value: done.value)
        end
      end

      # What to say to a call that gave a value without its name, given the name of its first input, or nil.
      def self.name_inputs(first) = first ? "every input is given by name, such as #{first}: …" : "this takes no input"

      private

      def name_inputs
        Call.name_inputs(@operation.verb == :creates ? @operation.input.fields.first&.name : @operation.id_name)
      end
    end
  end
end
