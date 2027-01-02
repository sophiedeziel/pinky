# frozen_string_literal: true

module Pinky
  # Pinky's own constants outside the public API (RFC 0008, "Everything else is internal").
  module Internal
    # Makes the id that `key` names among the aggregates of `kind`. Only Pinky calls this, since the form of an id is
    # internal. `store` is the token of the store that makes it; without one, the id is of no store.
    def self.id(kind, key, store: nil) = Id.send(:new, kind, -key.to_s, store)

    # Raises for a declaration that can't be right. Every such message ends with what to do next.
    def self.misdeclared(problem, next_step) = raise(ArgumentError, "#{problem}.\nNext: #{next_step}")

    # Runs an operation and returns its answer. An app calls it through its module. `unnamed` holds the values given
    # without a name, which no operation takes.
    def self.call(operation, values, unnamed: [], store: Current.store) = Call.new(operation, store).run(values, unnamed)

    # Runs a flow and returns its answer. An app calls it through its module. The block is FlowCall#run's.
    def self.run_flow(flow, values, unnamed: [], store: Current.store, &created)
      FlowCall.new(flow, store).run(values, unnamed, &created)
    end

    # Runs a listing and returns its answer, whose value is a list of rows. An app calls it through its module.
    def self.list(listing, values, unnamed: [], store: Current.store) = ListingCall.new(listing, store).run(values, unnamed)

    # What a caller passes to an operation, a flow or a listing, in the order a call judges it (RFC 0020). Raises when it
    # isn't declared whole, as a call does.
    def self.inputs(called)
      if called < Operation
        Declaration.check(called)
        Part.new(operation: called, renames: {}).needs
      elsif called < Listing
        ListingDeclaration.check(called)
        called.input.fields
      else
        # escape: Steep doesn't narrow what is left of the union.
        flow = (_ = called) #: singleton(Flow)
        flow.plan.input.fields
      end
    end
  end
end

require_relative "internal/refusal"
require_relative "internal/names"
require_relative "internal/keywords"
require_relative "internal/field"
require_relative "internal/value"
require_relative "internal/input"
require_relative "internal/answers"
require_relative "internal/condition"
require_relative "internal/rule"
require_relative "internal/machine"
require_relative "internal/evolve"
require_relative "internal/guard"
require_relative "internal/where"
require_relative "internal/answer"
require_relative "internal/declaration"
require_relative "internal/at_load"
require_relative "internal/transition"
require_relative "internal/memory_store"
require_relative "internal/scratch_store"
require_relative "internal/current"
require_relative "internal/attempt"
require_relative "internal/call"
require_relative "internal/part"
require_relative "internal/circle"
require_relative "internal/flow_declaration"
require_relative "internal/flow_run"
require_relative "internal/flow_call"
require_relative "internal/listing_declaration"
require_relative "internal/listing_call"
require_relative "internal/run"
require_relative "internal/search"
require_relative "internal/search/reading"

# The app's one store (RFC 0006, "One transaction, one store").
Pinky::Internal::STORE = Pinky::Internal::MemoryStore.new
