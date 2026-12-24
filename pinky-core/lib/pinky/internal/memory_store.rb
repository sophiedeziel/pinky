# frozen_string_literal: true

require "securerandom"

module Pinky
  module Internal
    # Keeps the history of every aggregate in this process, and forgets it all when the process ends. It is the reference
    # store: where another one keeps a promise of RFC 0006 differently, that one is wrong. The promises are the tests in
    # test/support/store_promises.rb.
    #
    # Transactions run one at a time, so none ever loses a conflict or has its block run again. A store that processes
    # share may run the block again when it loses, a limited number of times, and then raises (RFC 0006). So a block must
    # change nothing outside its transaction.
    class MemoryStore
      def initialize
        @histories = {} # kind => { id => events }
        @last_key = 0
        @token = SecureRandom.uuid.freeze # in every id it makes; random, so that no store of another process has it
        @turn = Mutex.new
      end

      # Waits for its turn, runs the block with a Transaction, and returns what the block returns. What the block
      # appended is kept once it ends. A block left early, by an error, a `break` or a `throw`, keeps nothing.
      def transaction
        @turn.synchronize do
          transaction = Transaction.new(@histories, @token) { @last_key += 1 }
          result =
            begin
              yield transaction
            ensure
              transaction.close
            end
          keep(transaction.close)
          result
        end
      end

      private

      # A Timeout or a Thread#kill that arrives here waits, since it would leave half of the changes.
      def keep(changed)
        Thread.handle_interrupt(Object => :never) do
          changed.each { |kind, histories| (@histories[kind] ||= {}).update(histories) }
        end
      end
    end
  end
end

require_relative "memory_store/transaction"
