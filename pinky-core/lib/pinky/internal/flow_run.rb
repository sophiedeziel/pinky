# frozen_string_literal: true

module Pinky
  module Internal
    # What a flow does, given a transaction and its judged input: each part in order, then the flow's rules. It opens no
    # transaction, so that production and the search run the same path (#62). Each part loads its aggregate from the
    # transaction, so it sees what the earlier parts appended.
    class FlowRun
      # An accepted flow: the state of each aggregate before the first part and after the last, under its id's name
      # without `_id`, and the values it answers with.
      Accepted = Data.define(:before, :after, :value)
      # A refused flow: the part that refused, its refusal, and what the part was given, by its own names, so that the
      # search can judge the refusal against the part (#62).
      Refused = Data.define(:part, :refusal, :given) do
        # @implements Refused

        # The part's refusal, its message prefixed with the part's name: "in AddTask: needs: the task has a title".
        def named
          Refusal.new(code: refusal.code, message: "in #{part.name.to_s.split("::").last}: #{refusal.message}", next: refusal.next)
        end
      end
      # One accepted part, and what it answered.
      Step = Data.define(:part, :done)

      def initialize(flow)
        @flow = flow
        @plan = flow.plan
      end

      # Raises Pinky::Violation when a part, or the flow, would break a rule, and when no Current.transaction is open: on
      # a refusal, what the earlier parts appended is still in the transaction, and only Current.transaction drops it.
      def run(transaction, input)
        unless Current.in_transaction?
          raise Violation, "#{@flow} was run outside Current.transaction, which would keep what a part appended before a refusal.\n" \
                           "Next: run it inside Pinky::Internal::Current.transaction, which keeps nothing of a refused flow."
        end

        values = input.to_h
        steps = @flow.parts.map do |part|
          given = part.needs.to_h { |field| [field.name, values[part.ours(field.name)]] }
          done = attempt(transaction, part, given)
          return Refused.new(part: part.operation, refusal: done, given:) if done.is_a?(Refusal)

          done.value.each { |theirs, value| values[part.ours(theirs)] = value }
          Step.new(part:, done:)
        end
        before = steps.uniq { |step| step.part.aggregate_name }.to_h { |step| [step.part.aggregate_name, step.done.before] }
        after = steps.to_h { |step| [step.part.aggregate_name, step.done.after] }
        check_rules(before, after, input)
        Accepted.new(before:, after:, value: steps.flat_map { |step| step.done.value.map { |theirs, value| [step.part.ours(theirs), value] } }.to_h)
      end

      private

      # One part, judged as a call of it would be: its input, whether its aggregate exists, then its guards.
      def attempt(transaction, part, given)
        attempt = Attempt.new(part.operation)
        judged = attempt.judge(given)
        return judged if judged.is_a?(Refusal)

        id, judged_input = judged
        attempt.run(transaction, id, judged_input)
      end

      def check_rules(before, after, input)
        seen_before = seen(before)
        seen_after = seen(after)
        broken = @flow.postconditions.find { |rule| !rule.holds?(seen_before, seen_after, input) }
        return unless broken

        # A broken rule, as an operation's is, so that a replay tells it from the app's other bugs (RFC 0007).
        message = "#{@flow} broke the rule #{broken.sentence.inspect}.\n" \
                  "Next: add a guard to one of its parts that refuses this call, or correct the rule."
        raise Transition::BrokenRule.new(message, rule: broken, by: @flow)
      end

      # The aggregates as the flow's rules see them, each by its name. One of another module that exposes no read of it
      # is left out, and named in `hidden`.
      def seen(states)
        hidden, shown = states.keys.partition { |name| @plan.sights.fetch(name).hidden? }
        Seen.new(shown.to_h { |name| [name, @plan.sights.fetch(name).of(states[name])] }, hidden)
      end
    end

    # The aggregates a flow's rule is given, each read by its name: `after.sailing`. A name the flow doesn't touch, or
    # one it may not see, raises.
    class Seen < BasicObject
      def initialize(states, hidden)
        @states = states
        @hidden = hidden
      end

      def method_missing(name, *args)
        return @states.fetch(name) if @states.key?(name) && args.empty?
        if @hidden.include?(name)
          ::Kernel.raise ::Pinky::Violation, "a flow's rule asked for #{name}, of another module that exposes no read of it.\n" \
                                             "Next: expose a read of it in its module: a flow's rules see another module's " \
                                             "aggregates only through what its exposed reads answer."
        end

        ::Kernel.raise ::Pinky::Violation, "a flow's rule asked for #{name}, which isn't an aggregate of the flow.\n" \
                                           "Next: name one of #{@states.keys.join(", ")}."
      end
    end
  end
end
