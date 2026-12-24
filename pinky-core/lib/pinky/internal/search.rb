# frozen_string_literal: true

module Pinky
  module Internal
    # Plays runs from the empty system, within bounds, and checks every rule after every step (RFC 0007). It calls the
    # app's own guards, `decide`, `evolve` and rules through Transition, and holds the system state itself, so it needs no
    # store. It goes breadth-first, as TLC does, so the first run found that goes wrong is one of the shortest.
    class Search
      # How far the search goes: steps in a run, aggregates of each kind, the integers and strings it gives as input, and
      # the states it explores at most. How an app sets them waits for a later RFC, so these are fixed (RFC 0007).
      Bounds = Data.define(:steps, :per_kind, :integers, :strings, :states)
      BOUNDS = Bounds.new(steps: 5, per_kind: 2, integers: [-1, 0, 1, 2].freeze, strings: ["", "a"].freeze, states: 10_000)

      # What the search found, the bounds it kept to, how many states it explored, and whether it played every run within
      # those bounds. It is false when it stopped at the most states.
      Result = Data.define(:findings, :bounds, :states, :exhausted)

      # A run whose last step goes wrong, played again as plain Ruby. `kind` is :violation, when the step breaks a rule;
      # :error, when the app's own code fails in another way, such as decide giving something that isn't a list of
      # events or evolve raising; :unjustified_refusal, when a guard refuses a call that would break no rule with its
      # code; or :fault, when the replay doesn't give what the search saw. That is a bug in Pinky.
      # `rule` is the rule that a violation breaks, or nil.
      Finding = Data.define(:kind, :run, :message, :rule)

      # Searches the operations that the modules expose. Offered ones are only called by flows (RFC 0004, "Boundaries"),
      # and a module's other constants are private. A listing is exposed too, but it decides nothing and changes no
      # state (RFC 0006), so it isn't a step.
      #
      # The block, if any, is given each state that is reached, with the steps that lead to it, the shortest runs first.
      def self.run(*modules, bounds: BOUNDS, &reached)
        operations = modules.flat_map do |mod|
          mod.constants.select { |constant| mod.exposes.include?(Names.snake(constant)) }.map { |constant| mod.const_get(constant) }
        end
        new(operations.select { |shown| shown < Operation }, bounds).run(&reached)
      end

      def initialize(operations, bounds)
        operations.each { |operation| Declaration.check(operation) }
        @operations = operations
        @bounds = bounds
        @kinds = operations.map(&:aggregate).uniq
      end

      # A system state is every aggregate by its id, in the order they were created. Each level holds the states that
      # the shortest runs lead to, beside one of those runs. Every state of a level is explored before the next level, so
      # the first run found is a shortest one.
      #
      # States are compared by value, and ids are counted in creation order. A known cost: two runs that create the
      # same aggregates in another order reach states that are equal up to renaming the ids, and they count as two. That
      # is safe, since both are explored, and it costs only time. #29's report per operation may show it.
      #
      # The bound on states holds as each one is reached, not once a level is built: a level can be far larger than the
      # one before it.
      def run
        @found = {}
        level = start
        seen = Set[level.first&.first]
        @bounds.steps.times do
          level = level.each_with_object(Array.new) do |(system, steps), reached|
            explore(system, steps) do |after, run|
              next if seen.include?(after)
              return result(seen.size, false) if seen.size >= @bounds.states

              seen << after
              yield after, run if block_given?
              reached << [after, run]
            end
          end
        end
        result(seen.size, true)
      end

      private

      def start = [[Hash.new.freeze, Array.new]]

      def result(states, exhausted) = Result.new(findings: @found.values, bounds: @bounds, states:, exhausted:)

      # Plays every step from `system`, keeps what goes wrong, and yields each state that an accepted call leads to, with
      # its run, as soon as it is reached.
      def explore(system, steps)
        @operations.each do |operation|
          calls(operation, system).each do |values|
            step = Run::Step.new(kind: :call, operation:, values:)
            after = play(system, step, [*steps, step])
            yield after, [*steps, step] if after
          end
        end
      end

      # Every input that the bounds give for one operation, with its own id first unless it creates.
      def calls(operation, system)
        own = if operation.verb == :creates
                return [] if system.keys.count { |id| id.kind == operation.aggregate } >= @bounds.per_kind

                [no_values]
              else
                system.keys.select { |id| id.kind == operation.aggregate }.map { |id| { operation.id_name => id } }
              end
        inputs = operation.input.fields.reduce([no_values]) do |given, field|
          given.flat_map { |values| choices(field, system).map { |value| { **values, field.name => value } } }
        end
        own.product(inputs).map { |id, input| { **id, **input } }
      end

      def no_values = {}

      # The values one field is given: its limits and the bounds' integers, kept within its limits, the strings, or the
      # ids of every aggregate there is, with one of each kind that doesn't exist.
      def choices(field, system)
        if field.type == Integer then [field.min, *@bounds.integers, field.max].compact.map { |number| within(field, number) }.uniq
        elsif field.type == String then @bounds.strings
        else [*system.keys, *@kinds.map { |kind| Run.missing(kind) }]
        end
      end

      def within(field, number)
        number = [number, field.min].max if field.min
        number = [number, field.max].min if field.max
        number
      end

      # The system after the step when it is accepted and changes something, or nil.
      def play(system, step, steps)
        operation = step.operation
        id = step.values[operation.id_name]
        id = nil unless id.is_a?(Id)
        before = id && system.fetch(id)
        input = operation.input.new(**step.values.except(operation.id_name))
        outcome = Transition.new(operation).judge(before, input)
        return judge(outcome, operation, before, input, steps) if outcome.is_a?(Refusal)
        return broke(outcome, operation, steps) if outcome.is_a?(Transition::Broken)
        return if operation.verb == :reads

        { **system, (id || Run.made(operation.aggregate, system.size + 1)) => outcome.after }.freeze
      rescue Violation => e
        found(:error, steps, Run::Outcome.new(verdict: :error, code: nil, message: e.message))
      rescue StandardError => e
        found(:error, steps, Run.error(e))
      end

      # The message is the one `run` raises, so that the replay gives it too.
      def broke(broken, operation, steps)
        message = broken.message(operation)
        found(:violation, steps, Run::Outcome.new(verdict: :violation, code: nil, message:), broken.rule)
      end

      # A refusal is justified when the call would have broken a rule that names the same code (RFC 0004, "Guards and
      # rules"). The status guard is the machine's own, so `unguarded` refuses with it as `run` does. A call that would
      # fail in another way isn't reported either: the guard keeps that bug out of every run.
      def judge(refusal, operation, before, input, steps)
        unguarded = begin
          Transition.new(operation).unguarded(before, input)
        rescue Violation, StandardError
          return
        end
        return if unguarded.is_a?(Refusal)
        return if unguarded.is_a?(Transition::Broken) && unguarded.code == refusal.code

        found(:unjustified_refusal, steps, Run::Outcome.new(verdict: :refused, code: refusal.code, message: refusal.message))
      end

      # Keeps the first run that goes wrong in this way, which is the shortest, once its replay gives the same outcomes.
      def found(kind, steps, last, rule = nil)
        run = Run.new(steps:)
        key = [kind, steps.last.operation, last.code, last.message]
        return if @found.key?(key)

        expected = [*Array.new(steps.size - 1) { Run::Outcome.new(verdict: :accepted, code: nil, message: nil) }, last]
        replayed = run.replay
        @found[key] = if replayed == expected
                        Finding.new(kind:, run:, message: message(kind, steps.last.operation, last), rule:)
                      else
                        Finding.new(kind: :fault, run:, message: fault(last, replayed.last), rule:)
                      end
        nil
      end

      def message(kind, operation, last)
        text = last.message.to_s
        return text if kind == :violation || (kind == :error && text.include?("\nNext: "))
        return "#{operation} raised #{text}.\nNext: correct decide or evolve, or refuse this call with a guard." if kind == :error

        "refused with #{last.code.inspect} (#{text}), but the call would have broken no rule that names " \
          "#{last.code.inspect}.\nNext: if this guard protects a rule, give that rule the same refusal code " \
          "(#{last.code.inspect}), or loosen the guard."
      end

      def fault(expected, replayed)
        "Pinky's search saw #{expected.deconstruct.inspect} at the last step, but playing the run again as plain Ruby " \
          "gave #{replayed&.deconstruct.inspect}.\nNext: report this run to Pinky: it is a bug in Pinky, not in the app."
      end
    end
  end
end
