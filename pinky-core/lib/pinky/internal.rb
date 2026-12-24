# frozen_string_literal: true

module Pinky
  # Pinky's own constants outside the public surface (RFC 0008, "Everything else is internal").
  module Internal
    # Makes the id that `key` names. Only Pinky calls this, since the form of an id is internal.
    def self.id(key) = Id.send(:new, -key.to_s)
  end
end

require_relative "internal/refusal"
require_relative "internal/names"
require_relative "internal/field"
require_relative "internal/value"
require_relative "internal/input"
require_relative "internal/rule"
require_relative "internal/evolve"
