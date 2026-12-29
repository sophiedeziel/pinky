# frozen_string_literal: true

module Pinky
  module Internal
    # What must stay true, whatever the code does (RFC 0004), as declared: a sentence and a condition. `refusal` is the
    # code of the guards that keep the rule, and `next` what they tell the caller to do. `accept` and `because` record
    # that the app settles for a lower level of guarantee; the check judges them (RFC 0008, "Accepting a lower level").
    Rule = Data.define(:sentence, :condition, :refusal, :next, :accept, :because) do
      # @implements Rule
      include Condition

      def initialize(sentence:, condition:, refusal: nil, next: nil, accept: nil, because: nil)
        super
        Names.check_sentence(sentence)
        unless condition
          Internal.misdeclared "#{sentence.inspect} needs a block that says when it holds",
                               "add { |…| … } with the condition."
        end

        Names.check_refusal(refusal) if refusal
        if self.next && !refusal
          Internal.misdeclared "#{sentence.inspect} has a next: but no refusal: to go with it",
                               "add refusal: :your_code beside it, or remove next:."
        end
        Rule.check_level(accept)
        Rule.check_reason(sentence.inspect, accept, because)
      end
    end

    # The levels of guarantee, strongest first (RFC 0008).
    Rule::LEVELS = %i[proved searched runtime].freeze

    # Raises unless an app may accept `level`, or nil for none.
    def Rule.check_level(level)
      return if level.nil? || Rule::LEVELS.include?(level)

      Internal.misdeclared "accept: is one of #{Rule::LEVELS.map(&:inspect).join(", ")}, got #{level.inspect}",
                           "write one of these levels, or remove accept:."
    end

    # Raises for a reason that nothing would use: `because` says why the app accepts a lower level.
    def Rule.check_reason(rule, level, because)
      return if level || because.nil?

      Internal.misdeclared "#{rule} has a because: but no accept: to go with it",
                           "add accept: with the level you settle for, such as accept: :searched, or remove because:."
    end
  end
end
