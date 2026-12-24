# frozen_string_literal: true

module Pinky
  module Internal
    # A listing's condition on each state, as declared (RFC 0006, "Listing many aggregates"). Like a guard's, it is pure,
    # and gives true or false and nothing else.
    Where = Data.define(:listing, :condition) do
      # @implements Where
      include Condition

      # What a message calls it, since a listing's condition has no sentence of its own.
      def sentence = "the where of #{listing}"
    end
  end
end
