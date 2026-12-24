# frozen_string_literal: true

module Pinky
  module Internal
    class MemoryStore
      # What a call or a whole flow reads and appends. Reads see its own appends, which the store keeps only at the end.
      # An id knows its kind, so only `create` and `list` are given one. A history is a frozen list of events.
      class Transaction
        # The new histories, by kind and id, for the store to keep.
        attr_reader :changed

        def initialize(kept, &next_key)
          @kept = kept
          @next_key = next_key
          @changed = {}
        end

        # Starts the history of a new aggregate, and returns its id.
        def create(kind, events)
          id = Internal.id(kind, @next_key.call)
          change(id, events.dup)
          id
        end

        # Adds the events to the end of a history.
        def append(id, events)
          history = load(id) or raise KeyError, "there is no #{id} to append to"
          change(id, history + events)
        end

        # The history of an aggregate, or nil if there is no such aggregate.
        def load(id) = @changed.dig(id.kind, id) || @kept.dig(id.kind, id)

        # The history of every aggregate of a kind, by id. Their order means nothing (RFC 0006).
        def list(kind) = @kept.fetch(kind, {}).merge(@changed.fetch(kind, {}))

        private

        def change(id, history) = (@changed[id.kind] ||= {})[id] = history.freeze
      end
    end
  end
end
