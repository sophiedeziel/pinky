# frozen_string_literal: true

module Pinky
  module Internal
    # One operation tried on a transaction that someone else opened: what a call and each part of a flow share. It is
    # judged in RFC 0004's order: its input, whether the aggregate exists, then its status and its guards. The first
    # "no" is the answer.
    class Attempt
      # An accepted attempt: the aggregate's id, its state before and after, and what the operation answers with.
      Done = Data.define(:id, :before, :after, :value)

      NOT_FOUND_NEXT = "Check the id, or create one first."
      OTHER_STORE_NEXT = "Use an id made in this store. In a test, make it inside the same Pinky.from_empty block."

      def initialize(operation)
        Declaration.check(operation)
        @operation = operation
      end

      # The id, or nil when the operation creates, with the declared input; or the refusal of the input. The id is
      # judged first.
      def judge(values)
        declared = @operation.input
        if @operation.verb == :creates
          judged = declared.judge(values)
          return judged.is_a?(Refusal) ? judged : [nil, judged]
        end

        id = @operation.id_field
        fields = [id, *declared.fields]
        problem = declared.problem(values, fields)
        return Input.refusal(problem, declared.next_step(values, fields)) if problem

        [values[id.name], declared.new(**values.except(id.name))]
      end

      # A store may run this again (RFC 0006), so it changes nothing outside the transaction. With `guarded: false`, the
      # written guards say yes (Transition#run).
      def run(transaction, id, input, guarded: true)
        before = id && load(transaction, id)
        return not_found(transaction.made?(id)) if id && before.nil?

        outcome = Transition.new(@operation).run(before, input, guarded:)
        return outcome if outcome.is_a?(Refusal)

        id = keep(transaction, id, outcome.events)
        # An operation that creates or changes answers with the id (RFC 0004), and a read doesn't.
        value = @operation.verb == :reads ? outcome.value : { @operation.id_name => id, **outcome.value }
        Done.new(id:, before:, after: outcome.after, value:)
      end

      private

      def kind = @operation.aggregate

      def load(transaction, id) = transaction.load(id)&.then { |events| kind.evolve.fold(events) }

      # Appends the events, or creates the aggregate with them, and returns its id.
      def keep(transaction, id, events)
        return transaction.create(kind, events) unless id

        transaction.append(id, events) unless @operation.verb == :reads
        id
      end

      def not_found(made_here)
        return Refusal.new(code: :not_found, message: "there is no such #{Names.words(kind)}", next: NOT_FOUND_NEXT) if made_here

        Refusal.new(code: :not_found, message: "this #{@operation.id_name} comes from another store", next: OTHER_STORE_NEXT)
      end
    end
  end
end
