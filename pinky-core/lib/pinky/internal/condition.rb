# frozen_string_literal: true

module Pinky
  module Internal
    # What a guard and a rule share: a sentence, and a block that says whether it holds.
    module Condition
      # Only true and false are answers. In Ruby 0 and -1 count as true, so a block that ends with a number would
      # always hold, and protect nothing.
      def holds?(...)
        result = condition.call(...)
        return result if result == true || result == false

        raise Violation, "#{sentence.inspect} gave #{result.inspect}, which is neither true nor false.\n" \
                         "Next: end its block with a comparison, such as >= or ==, which gives true or false."
      end
    end
  end
end
