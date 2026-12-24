# frozen_string_literal: true

module Pinky
  module Internal
    # One call of an operation. It is judged in RFC 0004's order: its input, whether the aggregate exists, then its
    # guards. The first "no" is the answer. Its events are stored only once every rule has been checked.
    class Call
      NOT_FOUND_NEXT = "Check the id, or create one first."

      def initialize(operation, store)
        Declaration.check(operation)
        @operation = operation
        @store = store
      end

      def run(values)
        id, input = judge_input(values)
        return Answer.new(refusal: input) if input.is_a?(Refusal)

        @store.transaction do
          before = id && load(id)
          next Answer.new(refusal: not_found) if id && before.nil?

          outcome = Transition.new(@operation).run(before, input)
          next Answer.new(refusal: outcome) if outcome.is_a?(Refusal)

          Answer.new(value: { **keep(id, outcome.events), **outcome.value })
        end
      end

      private

      def kind = @operation.aggregate

      # The id, or nil when the operation creates, and the declared input or its refusal. The id is judged first.
      def judge_input(values)
        return [nil, @operation.input.judge(values)] if @operation.verb == :creates

        name = @operation.id_name
        problem = values.key?(name) ? Field.declare(name, Id).problem(values[name]) : "#{name} is missing"
        [values[name], problem ? Input.refusal(problem) : @operation.input.judge(values.except(name))]
      end

      def load(id) = @store.load(kind, id)&.then { |events| kind.evolve.fold(events) }

      # Stores the events. An operation that creates or changes answers with the id (RFC 0004), and a read doesn't.
      def keep(id, events)
        case @operation.verb
        when :reads then return {}
        when :creates then id = @store.create(kind, events)
        when :changes then @store.append(kind, id, events)
        end
        { @operation.id_name => id }
      end

      def not_found
        Refusal.new(code: :not_found, message: "there is no such #{Names.words(kind)}", next: NOT_FOUND_NEXT)
      end
    end
  end
end
