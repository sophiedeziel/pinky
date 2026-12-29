# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Integer's methods hand an unknown value back to it, through `coerce` or `==`, or raise a TypeError, which stops
      # the walk. These three would answer "no" instead. Without an unknown value they do what Ruby does.
      # Only a check loads this, never an app in production.
      #
      # Two more wrong answers can't be caught here, because nothing here is asked. Watch stops at a Hash with
      # `compare_by_identity`, and RubysOwn refuses an app that redefines Integer's own `+`.
      module IntegerMeetsSymbolic
        def eql?(other) = SymbolicInteger === other ? other == self : super
        # escape: without this, equal? answers "no" for an unknown value, and the proof believes it. Every object has one,
        # but Ruby's own signatures give it to BasicObject alone.
        def equal?(other) = SymbolicInteger === other ? other.equal?(self) : super # steep:ignore UnexpectedSuper

        # `Integer === x`, which `case` and pattern matching use.
        module Type
          # escape: without this, `case x when Integer` answers "no" for an unknown value. Every class has a ===, but Ruby's
          # own signatures don't show it to a module that is prepended.
          def ===(other) = super || SymbolicInteger === other # steep:ignore UnexpectedSuper
        end
      end

      Integer.prepend(IntegerMeetsSymbolic)
      Integer.singleton_class.prepend(IntegerMeetsSymbolic::Type)
    end
  end
end
