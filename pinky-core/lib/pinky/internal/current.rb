# frozen_string_literal: true

module Pinky
  module Internal
    # What a call finds around it: the store it uses, and whether another call is running. Both are in Ruby's fiber
    # storage, which a thread or a fiber copies from the one that starts it, and no other thread sees.
    module Current
      # The app's one store, unless Pinky.from_empty gave this block another.
      def self.store = Fiber[:pinky_store] || STORE

      # Runs the block, and the threads it starts, on `store`.
      def self.on(store, &) = with(:pinky_store, store, &)

      # Runs one call, of an operation or of a whole flow, as one transaction, and returns the block's answer. A refusal
      # keeps nothing, not even what was appended before it. Only the outermost caller opens a transaction: a flow gives
      # its own to each part.
      #
      # A call inside another is found in the same thread, and in the threads and fibers it starts. A gap: a call handed
      # to a thread that already existed, through a Queue for example, isn't found. If the outer call waits for it, both
      # wait for ever.
      def self.transaction(store)
        if Fiber[:pinky_in_call]
          raise Violation, "a call was made inside another call.\n" \
                           "Next: remove it from decide, evolve, the guard or the rule that makes it. " \
                           "Pass what it needs as input, or use a flow to run several operations as one."
        end

        with(:pinky_in_call, true) do
          store.transaction do |transaction|
            answer = yield transaction
            break answer unless answer.ok?

            answer
          end
        end
      end

      # Runs a step that no call makes, for the proof. A call made inside it is refused as in production.
      def self.judging(&) = with(:pinky_in_call, true, &)

      # Whether a Current.transaction is open here: one a refusal leaves nothing of.
      def self.in_transaction? = Fiber[:pinky_in_call] ? true : false

      def self.with(key, value)
        before = Fiber[key]
        begin
          Fiber[key] = value
          yield
        ensure
          Fiber[key] = before
        end
      end
      private_class_method :with
    end
  end
end
