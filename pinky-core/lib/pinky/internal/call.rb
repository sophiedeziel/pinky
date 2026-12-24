# frozen_string_literal: true

module Pinky
  module Internal
    # One call of an operation. It is judged in RFC 0004's order: its input, whether the aggregate exists, then its
    # guards. The first "no" is the answer. Its events are stored only once every rule has been checked.
    class Call
      NOT_FOUND_NEXT = "Check the id, or create one first."
      OTHER_STORE_NEXT = "Use an id made in this store. In a test, make it inside the same Pinky.from_empty block."

      def initialize(operation, store)
        Declaration.check(operation)
        @operation = operation
        @store = store
      end

      def run(values, unnamed = [])
        return Answer.new(refusal: Input.refusal(name_inputs)) if unnamed.any?

        id, input = judge_input(values)
        return Answer.new(refusal: input) if input.is_a?(Refusal)

        Current.transaction(@store) { |transaction| answer(transaction, id, input) }
      end

      private

      # A store may run this again (RFC 0006), so it changes nothing outside the transaction.
      def answer(transaction, id, input)
        before = id && load(transaction, id)
        return Answer.new(refusal: not_found(transaction.made?(id))) if id && before.nil?

        outcome = Transition.new(@operation).run(before, input)
        return Answer.new(refusal: outcome) if outcome.is_a?(Refusal)

        Answer.new(value: { **keep(transaction, id, outcome.events), **outcome.value })
      end

      def kind = @operation.aggregate

      # What to say to a call that gave a value without its name, in the operation's own words.
      def name_inputs
        first = @operation.verb == :creates ? @operation.input.fields.first&.name : @operation.id_name
        first ? "every input is given by name, such as #{first}: …" : "this takes no input"
      end

      # The id, or nil when the operation creates, and the declared input or its refusal. The id is judged first.
      def judge_input(values)
        declared = @operation.input
        return [nil, declared.judge(values)] if @operation.verb == :creates

        id = Field.own_id(kind)
        problem = declared.problem(values, [id, *declared.fields])
        [values[id.name], problem ? Input.refusal(problem) : declared.new(**values.except(id.name))]
      end

      def load(transaction, id) = transaction.load(id)&.then { |events| kind.evolve.fold(events) }

      # Appends the events. An operation that creates or changes answers with the id (RFC 0004), and a read doesn't.
      def keep(transaction, id, events)
        case @operation.verb
        when :reads then return {}
        when :creates then id = transaction.create(kind, events)
        when :changes then transaction.append(id, events)
        end
        { @operation.id_name => id }
      end

      def not_found(made_here)
        return Refusal.new(code: :not_found, message: "there is no such #{Names.words(kind)}", next: NOT_FOUND_NEXT) if made_here

        Refusal.new(code: :not_found, message: "this #{@operation.id_name} comes from another store", next: OTHER_STORE_NEXT)
      end
    end
  end
end
