# frozen_string_literal: true

module Pinky
  module Internal
    # Keeps events in this process until the store of RFC 0006 replaces it (#20). A call appends once, after every
    # check, so there is nothing to undo.
    class StandIn
      def initialize
        @histories = {}
        @lock = Mutex.new
      end

      # Runs the block with no other transaction beside it.
      def transaction(&) = @lock.synchronize(&)

      # Keeps the first events of a new aggregate, and returns its id.
      def create(kind, events)
        id = Internal.id(kind, @histories.size + 1)
        @histories[[kind, id]] = events.dup
        id
      end

      def append(kind, id, events) = @histories.fetch([kind, id]).concat(events)

      # The events of an aggregate in order, or nil if there is no such aggregate.
      def load(kind, id) = @histories[[kind, id]]&.dup
    end
  end
end
