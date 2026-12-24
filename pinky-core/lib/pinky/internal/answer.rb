# frozen_string_literal: true

module Pinky
  module Internal
    # What every call returns: a value or a refusal (RFC 0008, "Calling an app"). The other one is nil.
    Answer = Data.define(:value, :refusal) do
      def initialize(value: nil, refusal: nil) = super(value: value&.freeze, refusal:)

      def ok? = refusal.nil?
    end
  end
end
