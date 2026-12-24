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
      # A refused flow: the part that refused, and its refusal.
      Refused = Data.define(:part, :refusal)

      def initialize(flow)
        @flow = flow
        @plan = flow.plan
      end

      # Raises Pinky::Violation when a part, or the flow, would break a rule. On a refusal, what the earlier parts
      # appended is still in the transaction: whoever opened it drops it, as Current.transaction does.
      def run(transaction, input)
        # escape: the input's values are the app's, as for Answer#value.
        values = input.to_h #: Hash[Symbol, untyped]
        # escape: an empty hash doesn't say what it will hold. The values are what parts answer, as for Answer#value.
        answered = {} #: Hash[Symbol, untyped]
        # escape: as for answered.
        before = {} #: Hash[Symbol, Aggregate?]
        # escape: as for answered.
        after = {} #: Hash[Symbol, Aggregate]
        @flow.parts.each do |part|
          done = attempt(transaction, part, values)
          return Refused.new(part: part.operation, refusal: done) if done.is_a?(Refusal)

          name = part.aggregate_name
          before[name] = done.before unless before.key?(name)
          after[name] = done.after
          done.value.each { |theirs, value| values[part.ours(theirs)] = answered[part.ours(theirs)] = value }
        end
        check_rules(before, after, input)
        Accepted.new(before:, after:, value: answered)
      end

      private

      # One part, judged as a call of it would be: its input, whether its aggregate exists, then its guards.
      def attempt(transaction, part, values)
        attempt = Attempt.new(part.operation)
        given = part.needs.to_h { |field| [field.name, values[part.ours(field.name)]] }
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

        raise Violation, "#{@flow} broke the rule #{broken.sentence.inspect}.\n" \
                         "Next: add a guard to one of its parts that refuses this call, or correct the rule."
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
