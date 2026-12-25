# frozen_string_literal: true

require "securerandom"

module Pinky
  module Internal
    # A store that keeps nothing: the search plays every flow step from one state on it (#77). It is seeded once, by the
    # block given to `new`, and then never changes. Each transaction starts from the seed and ends without keeping what
    # it appended, however its block ends: accepted, refused, raising or left early. So no step from a state changes
    # what the next one sees, by construction: the seed is frozen, and nothing writes to it. A transaction counts new ids
    # from where the seed stopped, so each one makes the same ids that a fresh store, seeded the same way, would.
    #
    # It is never shared: each state of a search has its own, and nothing in it changes, so threads can't race on it.
    class ScratchStore
      # What the block given to `new` returned.
      attr_reader :seeded

      def initialize
        token = SecureRandom.uuid.freeze
        keys = 0
        seeding = MemoryStore::Transaction.new({}, token) { keys += 1 }
        @seeded = yield seeding
        @kept = seeding.close.transform_values(&:freeze).freeze
        @token = token
        @keys = keys
        freeze
      end

      # Runs the block with a Transaction on the seed, and returns what the block returns. Nothing it appended is kept.
      def transaction
        keys = @keys
        transaction = MemoryStore::Transaction.new(@kept, @token) { keys += 1 }
        begin
          yield transaction
        ensure
          transaction.close
        end
      end
    end
  end
end
