# frozen_string_literal: true

module Pinky
  module Internal
    class MemoryStore
      # What a call or a whole flow reads and appends. Reads see its own appends, which the store keeps only at the end.
      # An id knows its kind, so only `create` and `list` are given one. An event stream is a frozen list of events.
      # It ends with its block: any later use raises, since what it read may have changed and nothing would be kept.
      class Transaction
        def initialize(kept, token, &next_key)
          @kept = kept
          @token = token
          @next_key = next_key
          @changed = {}
          @closed = false
        end

        # Ends the transaction, and returns the new event streams, by kind and id, for the store to keep.
        def close
          @closed = true
          @changed
        end

        # Starts the event stream of a new aggregate, and returns its id.
        def create(kind, events)
          check_open
          id = Internal.id(kind, @next_key.call, store: @token)
          change(id, events.dup)
          id
        end

        # Adds the events to the end of an event stream.
        def append(id, events)
          stream = load(id) or raise KeyError, "there is no #{id} to append to"
          change(id, stream + events)
        end

        # The event stream of an aggregate, or nil if there is no such aggregate.
        def load(id)
          check_open
          @changed.dig(id.kind, id) || @kept.dig(id.kind, id)
        end

        # Whether this store made the id. One that another store made has no event stream here.
        def made?(id)
          check_open
          id.made_by?(@token)
        end

        # The event stream of every aggregate of a kind, by id, in a frozen hash. Their order means nothing (RFC 0006).
        def list(kind)
          check_open
          (@kept[kind] || {}).merge(@changed[kind] || {}).freeze
        end

        private

        def check_open
          return unless @closed

          raise Violation, "a transaction was used after its block ended.\n" \
                           "Next: do all its reads and appends inside the block, and don't keep it."
        end

        def change(id, stream) = (@changed[id.kind] ||= {})[id] = stream.freeze
      end
    end
  end
end
