# frozen_string_literal: true

module Pinky
  module Internal
    # What one operation does to one aggregate, given its state and an input: the function that production, the checker
    # and the prover share (RFC 0007). It is pure and knows no store. The state before is nil when the operation creates.
    class Transition
      # An accepted call: the events that happen, the state after them, and the values that the call answers with.
      Accepted = Data.define(:events, :after, :value)

      def initialize(operation)
        @operation = operation
      end

      # The refusal of the first guard that says no, in the order they are written, or else what the call does. Raises
      # Pinky::Violation when that would break a rule.
      def run(before, input)
        given = [before, input].compact
        guard = @operation.guards.find { |g| !g.allows?(*given) }
        return refusal(guard) if guard
        return Accepted.new(events: [], after: before, value: read(before)) if @operation.verb == :reads

        events = decide(given)
        after = @operation.aggregate.evolve.fold(events, from: before)
        broken = broken_rule(before, after, input)
        violated "broke the rule #{broken.sentence.inspect}", "add a guard that refuses this call, or correct decide or evolve." if broken

        Accepted.new(events:, after:, value: values_of(events))
      rescue Misuse => e
        problem, next_step = e.message.split(/\.\nNext: /, 2)
        violated problem, next_step || "correct the guard, decide or evolve that built this value."
      end

      # The first rule that this step breaks, or nil: the invariants of the state after, then the postconditions.
      def broken_rule(before, after, input)
        @operation.aggregate.invariants.find { |rule| !rule.holds?(after) } ||
          @operation.postconditions.find { |rule| !rule.holds?(*[before, after, input].compact) }
      end

      private

      # A guard with no next step of its own takes the one of a rule with its code (RFC 0008, "The DSL").
      def refusal(guard)
        rules = @operation.aggregate.invariants + @operation.postconditions
        next_step = guard.next || rules.find { |rule| rule.refusal == guard.refusal && rule.next }&.next
        Refusal.new(code: guard.refusal, message: guard.sentence, next: next_step)
      end

      def decide(given)
        events = @operation.new.send(:decide, *given)
        violated "decided #{events.inspect}", "give a list of events, even for one." unless events.is_a?(Array)

        stray = events.find { |event| !@operation.emits.include?(event.class) }
        violated "decided #{stray.inspect}, which it doesn't emit", "name its event in emits, or don't decide it." if stray
        if events.empty? && @operation.verb == :creates
          violated "decided no event, so it created nothing", "decide the event that creates, or refuse with a guard."
        end
        events
      end

      def read(state)
        @operation.answers.to_h do |name, typed|
          value = state.public_send(name)
          problem = typed&.problem(value)
          violated "answered wrongly: #{problem}", "correct the method or the type in answers." if problem

          [name, value]
        end
      end

      # When several events have the value, the last one gives it.
      def values_of(events)
        @operation.answers.to_h do |name, _|
          event = events.reverse.find { |e| e.class.fields.any? { |field| field.name == name } } or
            violated "answers #{name}, but decided no event that has it", "decide one in every case, or don't answer it."
          [name, event.public_send(name)]
        end
      end

      def violated(problem, next_step) = raise(Violation, "#{@operation} #{problem}.\nNext: #{next_step}")
    end
  end
end
