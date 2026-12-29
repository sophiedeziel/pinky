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

      # Whether the call is given what it asks for: when not, `judge` refuses it, and this says no more. `judge` asks it
      # first, so the prover gets production's own answer for unknown inputs. The operation's own id has to be a real one,
      # of this kind or of another: the prover doesn't know the kind of an unknown id, and stops there.
      def fits?(values) = @operation.input.fit?(values, asked)

      # The id, or nil when the operation creates, with the declared input; or the refusal of the input. The id is
      # judged first.
      def judge(values)
        declared = @operation.input
        problem = declared.problem(values, asked) unless fits?(values)
        return Input.refusal(problem, declared.next_step(values, asked)) if problem
        return [nil, declared.new(**values)] if @operation.verb == :creates

        id = @operation.id_name
        [values[id], declared.new(**values.except(id))]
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

      # What a call has to give: the id first, unless it creates.
      def asked = @operation.verb == :creates ? @operation.input.fields : [@operation.id_field, *@operation.input.fields]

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
