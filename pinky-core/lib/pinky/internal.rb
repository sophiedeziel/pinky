# frozen_string_literal: true

module Pinky
  # Pinky's own constants outside the public surface (RFC 0008, "Everything else is internal").
  module Internal
    # Makes the id that `key` names among the aggregates of `kind`. Only Pinky calls this, since the form of an id is
    # internal.
    def self.id(kind, key) = Id.send(:new, kind, -key.to_s)

    # Raises for a declaration that can't be right. Every such message ends with what to do next.
    def self.misdeclared(problem, next_step) = raise(ArgumentError, "#{problem}.\nNext: #{next_step}")

    # Runs an operation and returns its answer. An app calls it through its module. `unnamed` holds the values given
    # without a name, which no operation takes.
    def self.call(operation, values, unnamed: [], store: STORE)
      return Answer.new(refusal: Input.refusal("every input is given by name, such as rides: 2")) if unnamed.any?

      Call.new(operation, store).run(values)
    end
  end
end

require_relative "internal/refusal"
require_relative "internal/names"
require_relative "internal/field"
require_relative "internal/value"
require_relative "internal/input"
require_relative "internal/condition"
require_relative "internal/rule"
require_relative "internal/evolve"
require_relative "internal/guard"
require_relative "internal/answer"
require_relative "internal/declaration"
require_relative "internal/transition"
require_relative "internal/stand_in"
require_relative "internal/call"

# Where calls keep their events until #20.
Pinky::Internal::STORE = Pinky::Internal::StandIn.new
