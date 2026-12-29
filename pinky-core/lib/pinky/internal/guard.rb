# frozen_string_literal: true

module Pinky
  module Internal
    # A condition on the state and the input under which a call may go ahead, as declared (RFC 0004). Its refusal
    # says that it needs the sentence.
    Guard = Data.define(:sentence, :condition, :refusal, :next) do
      # @implements Guard
      include Condition

      def initialize(sentence:, condition:, refusal: nil, next: nil)
        super
        Names.check_sentence(sentence)
        unless condition
          Internal.misdeclared "#{sentence.inspect} needs a block that says when a call may go ahead",
                               "add { |…| … } with the condition."
        end

        Internal.misdeclared "#{sentence.inspect} has no refusal:", "add refusal: :your_code, for the caller's program." unless refusal
        Names.check_refusal(refusal)
      end
    end
  end
end
