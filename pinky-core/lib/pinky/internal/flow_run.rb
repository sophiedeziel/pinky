# frozen_string_literal: true

module Pinky
  module Internal
    # What a flow does, given a transaction and its judged input: each part in order, then the flow's rules. It opens no
    # transaction, so that production and the search run the same path (#62). Each part loads its aggregate from the
    # transaction, so it sees what the earlier parts appended.
    class FlowRun
      # An accepted flow: the state of each aggregate before the first part that touched it and after the last one, under
      # its id's name without `_id`, and the values it answers with. Two names of one id show the same two states. A name
      # in `split` stood for two aggregates, so it is in neither. `created` are the ids of the aggregates its parts
      # created, in their order: a later part may answer another id under the name of one, so `value` doesn't tell them
      # (#164).
      Accepted = Data.define(:before, :after, :split, :value, :created)
      # A refused flow: the part that refused, its refusal, what the part was given, by its own names, and its place in
      # the flow's parts, so that the search can judge the refusal against the part (#62) and the flow's rules (#74).
      Refused = Data.define(:part, :refusal, :given, :at) do
        # @implements Refused

        # The part's refusal, its message prefixed with the part's name: "in AddTask: needs: the task has a title".
        def named
          Refusal.new(code: refusal.code, message: "in #{part.name.to_s.split("::").last}: #{refusal.message}", next: refusal.next)
        end
      end
      # One accepted part, and what it answered.
      Step = Data.define(:part, :done)

      # What is running, for who catches an error: the place of a part in the flow, :rules once every part is done, or nil
      # before the first one (#169).
      attr_reader :playing

      # Where in the flow an error was raised, given what was running then (`playing`): "in AddTask, part 1 of AddTwo". A flow
      # reads what its rules would see also when it has none, and another module's exposed read can raise there.
      def self.place(flow, playing)
        case playing
        when nil then "as #{flow} judged its input, before any part ran"
        when :rules
          flow.postconditions.empty? ? "as #{flow} read what its parts did, after all of them ran" : "as #{flow} checked its own rules, after all its parts ran"
        else "in #{flow.parts.fetch(playing).operation}, part #{playing + 1} of #{flow}"
        end
      end

      def initialize(flow)
        @flow = flow
        @playing = nil
        @plan = flow.plan
        # Made with the run, which checks each part's declaration once, however many times the run is played: the search
        # plays one run of a flow from every state (#117).
        @attempts = flow.parts.map { |part| Attempt.new(part.operation) }
      end

      # Raises Pinky::Violation when a part, or the flow, would break a rule, and when no Current.transaction is open: on
      # a refusal, what the earlier parts appended is still in the transaction, and only Current.transaction drops it.
      def run(transaction, input)
        outcome = play(transaction, input)
        check_rules(outcome, input) if outcome.is_a?(Accepted)
        outcome
      end

      # The parts in order, without the flow's rules: Accepted or Refused. The part at `unguarded`, if any, is played with
      # its written guards saying yes, so that the search can judge its refusal against the flow's rules (#74). Raises as
      # `run` does when a part would break a rule.
      def play(transaction, input, unguarded: nil)
        unless Current.in_transaction?
          raise Violation, "#{@flow} was run outside Current.transaction, which would keep what a part appended before a refusal.\n" \
                           "Next: run it inside Pinky::Internal::Current.transaction, which keeps nothing of a refused flow."
        end

        values = input.to_h
        steps = @flow.parts.each_with_index.map do |part, at|
          @playing = at
          given = part.needs.to_h { |field| [field.name, values[part.ours(field.name)]] }
          done = attempt(transaction, @attempts.fetch(at), given, guarded: at != unguarded)
          return Refused.new(part: part.operation, refusal: done, given:, at:) if done.is_a?(Refusal)

          done.value.each { |theirs, value| values[part.ours(theirs)] = value }
          Step.new(part:, done:)
        end
        @playing = :rules
        accepted(steps)
      end

      # Every rule of the flow that this run of its parts breaks, in the order they are written.
      def broken_rules(accepted, input)
        seen_before = seen(accepted.before, accepted.split)
        seen_after = seen(accepted.after, accepted.split)
        @flow.postconditions.reject { |rule| rule.holds?(seen_before, seen_after, input) }
      end

      private

      # What the parts came to, as the flow's rules see it: the whole flow's before and after of each aggregate, taken by
      # its id and not by the names the parts give it (#146, RFC 0004). A later part may see what an earlier one did; a
      # rule of the flow never does.
      def accepted(steps)
        # A later entry wins, so read backwards it is each aggregate's first step that gives its state before.
        first = steps.reverse.to_h { |step| [step.done.id, step.done.before] }
        last = steps.to_h { |step| [step.done.id, step.done.after] }

        ids = steps.group_by { |step| step.part.aggregate_name }.transform_values { |under| under.map { |step| step.done.id }.uniq }
        one, two = ids.partition { |_, under| under.size == 1 }
        before = one.to_h { |name, under| [name, first.fetch(under.fetch(0))] }
        after = one.to_h { |name, under| [name, last.fetch(under.fetch(0))] }
        value = steps.flat_map { |step| step.done.value.map { |theirs, answered| [step.part.ours(theirs), answered] } }.to_h
        created = steps.select { |step| step.part.operation.verb == :creates }.map { |step| step.done.id }
        Accepted.new(before:, after:, split: two.map { |name, _| name }, value:, created:)
      end

      # One part, judged as a call of it would be: its input, whether its aggregate exists, then its guards, unless
      # `guarded` is false.
      def attempt(transaction, attempt, given, guarded:)
        judged = attempt.judge(given)
        return judged if judged.is_a?(Refusal)

        id, judged_input = judged
        attempt.run(transaction, id, judged_input, guarded:)
      end

      def check_rules(accepted, input)
        rules = broken_rules(accepted, input)
        broken = rules.first
        return unless broken

        # A broken rule, as an operation's is, so that a replay tells it from the app's other bugs (RFC 0007).
        message = "#{@flow} broke the rule #{broken.sentence.inspect}.\n" \
                  "Next: add a guard to one of its parts that refuses this call, or correct the rule."
        raise Transition::BrokenRule.violation(message, rule: broken, by: @flow, rules:)
      end

      # The aggregates as the flow's rules see them, each by its name. One of another module that exposes no read of it
      # is left out, and named in `hidden`.
      def seen(states, split)
        hidden, shown = states.keys.partition { |name| @plan.sights.fetch(name).hidden? }
        Seen.new(shown.to_h { |name| [name, @plan.sights.fetch(name).of(states[name])] }, hidden, split)
      end
    end

    # The aggregates a flow's rule is given, each read by its name: `after.sailing`. A name the flow doesn't touch, or
    # one it may not see, raises.
    class Seen < BasicObject
      def initialize(states, hidden, split)
        @states = states
        @hidden = hidden
        @split = split
      end

      def method_missing(name, *args)
        return @states.fetch(name) if @states.key?(name) && args.empty?
        if @split.include?(name)
          ::Kernel.raise ::Pinky::Violation, "a flow's rule asked for #{name}, which stood for two aggregates in this call, as when " \
                                             "a part answers another id under a name an earlier part used.\n" \
                                             "Next: rename that answer in its part, so that each name means one aggregate."
        end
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
