# frozen_string_literal: true

module Pinky
  module Internal
    # What one operation does to one aggregate, given its state and an input: the function that production, the checker
    # and the prover share (RFC 0007). It is pure and knows no store. The state before is nil when the operation creates.
    class Transition
      # An accepted call: the events that happen, the state after them, and the values that the call answers with.
      Accepted = Data.define(:events, :after, :value)
      
      # A call that got past the guards and would break `rule`: an invariant, a postcondition or the machine. `code` is the
      # refusal that the rule names, or nil.
      Broken = Data.define(:rule, :code, :problem, :next_step)

      def initialize(operation)
        @operation = operation
      end

      # The refusal of the status, or else of the first guard that says no in the order they are written, or else what
      # the call does. Raises Pinky::Violation when that would break a rule.
      def run(before, input)
        refused = wrong_status(before)
        return refused if refused

        guard = @operation.guards.find { |g| !g.holds?(*[before, input].compact) }
        return refusal(guard) if guard

        outcome = play(before, input)
        violated(outcome.problem, outcome.next_step) if outcome.is_a?(Broken)
        outcome
      end

      # What the call would do if every guard the app wrote said yes, so that the search can judge a refusal (RFC 0007):
      # Accepted, or Broken at the first rule it breaks, which it doesn't raise. Nothing is stored. The status guard is
      # still judged, as in `run`, because Pinky derives it from the machine and the app doesn't write it (RFC 0004).
      def unguarded(before, input) = wrong_status(before) || play(before, input)

      # The first rule that this step breaks, or nil: the invariants of the state after, then the postconditions.
      def broken_rule(before, after, input)
        @operation.aggregate.invariants.find { |rule| !rule.holds?(after) } ||
          @operation.postconditions.find { |rule| !rule.holds?(*[before, after, input].compact) }
      end

      private

      def machine = @operation.aggregate.machine

      # The status guard, derived from the machine (RFC 0004): the refusal when no event the operation emits may happen in
      # this status, or nil. An operation that creates has no status before, and one that reads emits nothing. The first
      # event in `emits` decides the code, so that the same call always gets the same one.
      def wrong_status(before)
        return unless (machine = self.machine) && @operation.verb == :changes

        status = machine.status_of(before)
        return if @operation.emits.any? { |event| machine.allows?(status, event) }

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
      def play(before, input)
        return Accepted.new(events: [], after: before, value: read(before)) if before && @operation.verb == :reads

        events = decide([before, input].compact)
        after = before
        events.each do |event|
          machine = self.machine
          return wrong_move(machine, after, event) if machine && !machine.allows?(machine.status_of(after), event.class)

          after = @operation.aggregate.evolve.apply(after, event)
        end
        violated "decided no event, so it created nothing", "decide the event that creates, or refuse with a guard." unless after
        rule = broken_rule(before, after, input)
        return broken(rule) if rule

        Accepted.new(events:, after:, value: values_of(events))
      end

      def broken(rule)
        Broken.new(rule:, code: rule.refusal, problem: "broke the rule #{rule.sentence.inspect}",
                   next_step: "add a guard that refuses this call, or correct decide or evolve.")
      end

      # The code is the one the status guard gives for this event.
      def wrong_move(machine, state, event)
        Broken.new(rule: machine, code: machine.refusal_for(event.class).first,
                   problem: "decided #{event.class} while the #{status_words(machine.status_of(state))}, which its machine doesn't allow",
                   next_step: "add a guard that refuses this call, or a line to the machine.")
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
