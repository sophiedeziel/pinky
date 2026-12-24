# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Integer's methods hand an unknown value back to it, through `coerce` or `==`, or raise a TypeError, which stops
      # the walk. These three would answer "no" instead. Without an unknown value they do what Ruby does.
      module IntegerMeetsSymbolic
        def eql?(other) = SymbolicInteger === other ? other == self : super
        def equal?(other) = SymbolicInteger === other ? other.no_translation(:equal?) : super

        # `Integer === x`, which `case` and pattern matching use.
        module Type
          def ===(other) = super || SymbolicInteger === other
        end
      end

      Integer.prepend(IntegerMeetsSymbolic)
      Integer.singleton_class.prepend(IntegerMeetsSymbolic::Type)
    end
  end
end
