# frozen_string_literal: true

module Pinky
  # Runs the block on an empty store, and returns what the block returns. Only the block and the threads it starts see
  # that store, so tests can run in parallel (RFC 0008, "Calling an app").
  def self.from_empty(&block)
    Internal.misdeclared "Pinky.from_empty needs a block", "write Pinky.from_empty { … }, with the calls inside." unless block

    Internal::Current.on(Internal::MemoryStore.new, &block)
  end
end
