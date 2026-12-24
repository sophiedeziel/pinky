# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Integer's methods hand an unknown value back to it, through `coerce` or `==`, or raise a TypeError, which stops
      # the walk. These three would answer "no" instead. Without an unknown value they do what Ruby does.
      # Only a check loads this, never an app in production.
      #
      # Two wrong answers remain, because nothing here is asked: a Hash with `compare_by_identity` never finds an
      # unknown value, and an app that redefines Integer's own `+` gets the translation of Ruby's.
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
