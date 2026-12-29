# frozen_string_literal: true

module Pinky
  module Internal
    # What one operation does to one aggregate, given its state and an input: the function that production, the checker
    # and the prover share (RFC 0007). It is pure and knows no store. The state before is nil when the operation creates.
    class Transition
      # An accepted call: the events that happen, the state after them, and the values that the call answers with.
      Accepted = Data.define(:events, :after, :value)

      # A call that got past the guards and would break `rule`: an invariant, a postcondition or the machine. `code` is the
      # refusal that the rule names, or nil. `codes` are those of every rule the call breaks, so that the search judges a
      # refusal against all of them, not only the first one written (RFC 0004, "Guards and rules", #68). `rules` are
      # those rules, so that none of them is called searched (#26).
      Broken = Data.define(:rule, :code, :codes, :rules, :problem, :next_step) do
        # @implements Broken

        # What production raises.
        def message(operation) = "#{operation} #{problem}.\nNext: #{next_step}"
      end

      # What marks the Pinky::Violation that `run` raises for a Broken, so that a replay can tell a broken rule from the
      # app's other bugs (RFC 0007). A module and not a class of its own, so that the error's class is Pinky::Violation,
      # the only one that RFC 0008 makes public (#107).
      # Copy such an error with `clone`, never `dup`, which loses the marker.
      module BrokenRule
        # The rule, the operation or the flow that breaks it, and every rule it breaks.
        attr_reader :rule, :by, :rules

        # The Pinky::Violation to raise.
        def self.violation(message, rule:, by:, rules:)
          # escape: Steep doesn't know that extend adds a module's methods.
          violation = _ = Violation.new(message).extend(self)
          violation.broken(rule, by, rules)
        end

        def broken(rule, by, rules)
          @rule = rule
          @by = by
          @rules = rules
          self
        end
      end

      def initialize(operation)
        @operation = operation
      end

      # The refusal of the status, or else of the first guard that says no in the order they are written, or else what
      # the call does. Raises Pinky::Violation when that would break a rule. With `guarded: false`, the written guards say
      # yes, as in `unguarded`, so that the search can play a flow with one of its parts unguarded (#74).
      def run(before, input, guarded: true)
        outcome = guarded ? judge(before, input) : unguarded(before, input)
        raise BrokenRule.violation(outcome.message(@operation), rule: outcome.rule, by: @operation, rules: outcome.rules) if outcome.is_a?(Broken)

        outcome
      end

      # What `run` comes to, with a broken rule given as Broken instead of raised, so that the search can tell it from
      # the other bugs that raise Pinky::Violation (RFC 0007). With `only`, no other rule is checked after the step, so that
      # the prover can judge each one by itself. The machine is always judged: it decides whether there is a state after.
      def judge(before, input, only: nil)
        refused = wrong_status(before)
        return refused if refused

        guard = @operation.guards.find { |g| !g.holds?(*[before, input].compact) }
        return refusal(guard) if guard

        play(before, input, only)
      end

      # What the call would do if every guard the app wrote said yes, so that the search can judge a refusal (RFC 0007):
      # Accepted, or Broken at the first rule it breaks, which it doesn't raise. Nothing is stored. The status guard is
      # still judged, as in `run`, because Pinky derives it from the machine and the app doesn't write it (RFC 0004).
      # With `only`, as in `judge`.
      def unguarded(before, input, only: nil) = wrong_status(before) || play(before, input, only)

      # Whether the machine refuses the call in this status, before any guard is asked (RFC 0004). An operation that
      # creates has no status before, and one that reads emits nothing.
      def refuses?(status)
        machine = self.machine or return false

        @operation.verb == :changes && @operation.emits.none? { |event| machine.allows?(status, event) }
      end

      # The first rule that this step breaks, or nil.
      def broken_rule(before, after, input) = broken_rules(before, after, input).first

      # Every rule that this step breaks, in the order they are written: the invariants of the state after, then the
      # postconditions.
      def broken_rules(before, after, input, only = nil)
        @operation.aggregate.invariants.reject { |rule| !judged?(rule, only) || rule.holds?(after) } +
          @operation.postconditions.reject { |rule| !judged?(rule, only) || rule.holds?(*[before, after, input].compact) }
      end

      private

      def judged?(rule, only) = only.nil? || rule.equal?(only)

      def machine = @operation.aggregate.machine

      # The status guard, derived from the machine (RFC 0004): the refusal when no event the operation emits may happen in
      # this status, or nil. The first event in `emits` decides the code, so that the same call always gets the same one.
      def wrong_status(before)
        return unless (machine = self.machine) && @operation.verb == :changes

        status = machine.status_of(before)
        return unless refuses?(status)

        code, next_step = machine.refusal_for(@operation.emits.fetch(0))
        wanted = machine.statuses_for(@operation.emits).map { |name| words(name) }.join(" or ")
        message = needs("the #{Names.words(@operation.aggregate)} is #{wanted}")
        Refusal.new(code:, message: status ? "#{message} (it is #{words(status)})" : message, next: next_step)
      end

      # A sentence says what must hold. On its own, a refusal would read as if it did.
      def needs(sentence) = "needs: #{sentence}"

      def status_words(status)
        "#{Names.words(@operation.aggregate)} #{status ? "is #{words(status)}" : "doesn't exist yet"}"
      end

      def words(status) = status.name.tr("_", " ")

      # What a call that got past its guards does: Accepted, or Broken at the first rule it breaks. Only here is a move the
      # machine doesn't allow broken: a replay never is.
      def play(before, input, only = nil)
        return Accepted.new(events: [], after: before, value: read(before)) if before && @operation.verb == :reads

        events = decide([before, input].compact)
        after = before
        events.each do |event|
          machine = self.machine
          return wrong_move(machine, after, event) if machine && !machine.allows?(machine.status_of(after), event.class)

          after = state_after(after, event)
        end
        violated "decided no event, so it created nothing", "decide the event that creates, or refuse with a guard." unless after
        rules = broken_rules(before, after, input, only)
        return broken(rules) unless rules.empty?

        Accepted.new(events:, after:, value: values_of(events))
      end

      def state_after(state, event)
        @operation.aggregate.evolve.apply(state, event)
      rescue Violation => e
        PastLimit.of_state(e, @operation.aggregate)
        raise
      end

      # Broken at the first rule, which `run` names, with the codes of all of them.
      def broken(rules)
        rule = rules.fetch(0)
        Broken.new(rule:, code: rule.refusal, codes: rules.filter_map(&:refusal).uniq, rules:, problem: "broke the rule #{rule.sentence.inspect}",
                   next_step: let_through(rule.refusal) || "add a guard that refuses this call, or correct decide or evolve.")
      end

      # The code is the one the status guard gives for this event.
      def wrong_move(machine, state, event)
        code = machine.refusal_for(event.class).first
        Broken.new(rule: machine, code:, codes: [*code], rules: [machine],
                   problem: "decided #{event.class} while the #{status_words(machine.status_of(state))}, which its machine doesn't allow",
                   next_step: let_through(code) || "add a guard that refuses this call, or a line to the machine.")
      end

      # A guard that refuses with the broken rule's code was written to keep it, and said yes: it is the one to change.
      def let_through(code)
        guard = code && @operation.guards.find { |g| g.refusal == code }
        "the guard #{guard.sentence.inspect} let this call through: tighten it." if guard
      end

      # A guard with no next step of its own takes the one of a rule, or a machine's line, with its code (RFC 0008, "The
      # DSL").
      def refusal(guard)
        machine = self.machine
        rules = [*@operation.aggregate.invariants, *@operation.postconditions]
        rules += [machine, *machine.moves] if machine
        next_step = guard.next || rules.find { |rule| rule.refusal == guard.refusal && rule.next }&.next
        Refusal.new(code: guard.refusal, message: needs(guard.sentence), next: next_step)
      end

      def decide(given)
        events = @operation.new.send(:decide, *given)
        violated "decided #{events.inspect}", "give a list of events, even for one." unless events.is_a?(Array)

        stray = events.find { |event| !@operation.emits.include?(event.class) }
        violated "decided #{stray.inspect}, which it doesn't emit", "name its event in emits, or don't decide it." if stray
        events
      end

      def read(state) = Answers.read(@operation, state, @operation.answers)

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
