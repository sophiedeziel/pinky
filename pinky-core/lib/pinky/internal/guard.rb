# frozen_string_literal: true

module Pinky
  module Internal
    # A condition on the state and the input under which a call may go ahead, as declared (RFC 0004). The sentence is
    # the message of its refusal.
    Guard = Data.define(:sentence, :condition, :refusal, :next) do
      def initialize(sentence:, condition:, refusal:, next: nil)
        super
        Names.check_sentence(sentence)
        raise ArgumentError, "#{sentence.inspect} needs a block that says when a call may go ahead" unless condition

        Names.check_refusal(refusal)
      end

      def allows?(...) = condition.call(...) ? true : false
    end
  end
end
