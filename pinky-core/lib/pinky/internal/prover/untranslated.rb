# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Every method of an integer, each one stopping the walk. SymbolicInteger includes it, and overrides the methods
      # that have an exact translation. So a method nobody thought of, or one that a later Ruby adds, is never a guess.
      module Untranslated
        # Ruby's own version of these is right for an unknown value too. `between?` and `clamp` only compare.
        SAFE = %i[
          ! != !~ nil? itself then yield_self tap freeze frozen? between? clamp
          send __send__ public_send
        ].freeze

        (Integer.public_instance_methods - SAFE).each do |name|
          define_method(name) do |*, **|
            # escape: Ruby's own signature doesn't say that self is the unknown value.
            # @type self: Untranslated
            no_translation(name)
          end
        end

        # A method that integers don't have, or that was added to them after the prover was loaded.
        def method_missing(name, ...) = no_translation(name)

        # escape: every object has a respond_to_missing?, but Ruby's own signatures leave it out.
        def respond_to_missing?(name, include_all) = Integer.method_defined?(name) || super # steep:ignore UnexpectedSuper
      end
    end
  end
end
