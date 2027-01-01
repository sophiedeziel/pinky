# frozen_string_literal: true

require_relative "unwatched"
require_relative "search/coverage"
require_relative "search/inputs"

module Pinky
  module Internal
    # Plays runs from the empty system, within bounds, and checks every rule after every step (RFC 0007). It calls the
    # app's own guards, `decide`, `evolve` and rules through Transition, and holds the system state itself, so it needs no
    # shared store. A flow is one step, played through FlowRun as production plays it, on a store of its own (#62), which
    # each state seeds once (#77). It goes breadth-first, as TLC does, so the first run found that goes wrong is one of
    # the shortest.
    #
    # A limit: the search, like the proof, assumes app code is pure (RFC 0004, RFC 0007). It plays each distinct call
    # once (#117), so impure code can give other findings than a run in production.
    class Search
      # How far the search goes: steps in a run, aggregates of each kind, the states it explores at most, and the inputs of
      # one call that it tries at most from one state, for each aggregate the call is made on (RFC 0023). An app sets these
      # four in its settings file, which only pnk reads (RFC 0012), and `values`, which says what an Integer field
      # with both a `min:` and a `max:` is given (RFC 0017): `:field_limits_and_samples`, or `:field_limits` for those two
      # numbers only. `integers` are the small numbers that an Integer field is given, beside the ones at its own limits,
      # and `strings` the texts: no app sets those. `kept` are the numbers that an Integer field of a call is given too, by
      # the call and the field's name: `keep:` under `ratchet:` sets them (RFC 0016).
      Bounds = Data.define(:steps, :per_kind, :integers, :strings, :states, :inputs, :values, :kept) do
        # @implements Bounds

        def initialize(steps:, per_kind:, integers:, strings:, states:, inputs:, values:, kept: {}) = super

        def field_limits? = values == :field_limits

        # The values that a field of `called` is given, in order. Not for an id: those depend on the state. A kept number
        # that the field's limits don't allow isn't given: the call would be refused before any guard runs.
        def tries(field, called = nil)
          return strings unless field.type == Integer

          more = kept[called]&.fetch(field.name, nil).to_a.select { |number| field.wrong(number).nil? }
          (integers_of(field) + more).uniq.sort
        end

        # What to do about something the search never saw. With field limits only, a value it left out may be the reason,
        # and an app could be told to remove a guard that works, so the next step names `values:` (RFC 0017, "A finding names
        # `values:`"). It comes after `otherwise` when that names a bound (`bound`): more steps may build the value, and
        # going back to samples can make the search go less far. `last` is what holds only once all of it was tried.
        def next_step(otherwise, bound: false, last: "")
          return "#{otherwise}#{last}" unless field_limits?
          return "#{otherwise} #{ALSO_VALUES}#{last}" if bound

          "set values: field_limits_and_samples for this module in pinky.yml, since a value between an input's two limits " \
            "may be what is missing. Otherwise, #{otherwise}#{last}"
        end

        private

        # The integers an Integer field is given, in order: the union of `integers`, each of the field's limits, and
        # the value one inside each limit, all kept within the limits (RFC 0012, "The values it tries"). A value past a
        # limit isn't tried: the call would be refused as :invalid_input before any guard runs. With field limits only, a
        # field with both limits is given those two (RFC 0017). Any other is given the same as before: its limits alone would
        # be one value or none, and a call that takes it would never be played.
        def integers_of(field)
          min = field.min
          max = field.max
          return [min, max].uniq if min && max && field_limits?

          tried = [*integers]
          tried.push(min, min + 1) if min
          tried.push(max - 1, max) if max
          tried.reject! { |number| number < min } if min
          tried.reject! { |number| number > max } if max
          tried.uniq.sort
        end
      end
      # What a next step says of the values that field limits leave out, once it has named a bound.
      ALSO_VALUES = "If that doesn't help, a value between an input's two limits may be what is missing: values: field_limits_and_samples " \
                    "for this module tries a few of those too, and the search may then go less far."
      # How a search with field limits only says so, wherever it says how far it went (RFC 0017, "The level says it").
      FIELD_LIMITS = "each input with two limits tried at those limits only"
      # Pinky's defaults (RFC 0012, "The defaults"). Changing one changes what Pinky guarantees, and needs an RFC.
      BOUNDS = Bounds.new(steps: 5, per_kind: 2, integers: [-1, 0, 1, 2].freeze, strings: ["", "a"].freeze, states: 200_000,
                          inputs: 10_000, values: :field_limits_and_samples)
      # In seconds, for one call of the app's code (#475). The longest in the four apps took 0.12 s.
      CALL_SECONDS = 10

      # What the search found, the bounds it kept to, how many states it explored, whether it reached every state within
      # those bounds, the steps it covered, and the flows that one of them accepted. The steps covered are the last level
      # it completed, so every state reachable in that many steps, with the inputs that were tried, was reached and checked
      # (RFC 0012, RFC 0023). `exhausted` is false when it stopped at the most states, and when it left inputs out: `stopped?`
      # tells the first from the second. `coverage` is what it reached on the way (#26).
      Result = Data.define(:findings, :bounds, :states, :exhausted, :steps_covered, :accepted, :coverage, :plays) do
        # @implements Result

        # `plays` are the flows that the proof called with only some of their inputs, when it looked for a run of its own from
        # the states of this search, each with the most it had in a state. They hide nothing that the search saw, so they aren't in
        # `coverage`, but the check left them out too (RFC 0023).
        def initialize(findings:, bounds:, states:, exhausted:, steps_covered:, accepted:, coverage:, plays: {}) = super

        # This search with what the proof's plays left out.
        def played(plays) = plays.empty? ? self : with(plays:, exhausted: false)

        # A number with its noun: "1 step", "2 steps".
        def self.counted(number, noun) = "#{number} #{noun}#{"s" unless number == 1}"

        # A number as a person writes it: 200,000.
        def self.grouped(number) = number.to_s.reverse.scan(/\d{1,3}/).join(",").reverse

        # Whether it met its cap on states, before every run within the other bounds was played.
        def stopped? = steps_covered < bounds.steps

        # The calls that had more inputs than the bounds allow, each with the most it had in a state: the search's own, and
        # those that only the proof made.
        def left_out = coverage.left_out.merge(plays) { |_, *counts| counts.max.to_i }

        # What a person reads of a search that left inputs out, on lines of its own, or nil when it left out none (RFC 0023,
        # "What "searched" then means").
        def in_part
          return if left_out.empty?

          tried = Result.grouped(bounds.inputs)
          ["searched in part: some inputs were left out",
           *left_out.map { |called, count| "  #{called}: #{tried_of(called, count)}" },
           "  #{reached}",
           "  Next: to try more, raise inputs: above #{tried} in pinky.yml."].join("\n")
        end

        # What to do about something never seen when inputs were left out, or nil when none were: the one that shows it may be
        # among them. It names the ones of `calls` that are over the limit, and otherwise every call that is, since a left-out
        # input can lead to a state that another call needs (RFC 0023, "When something was never seen"). What only the proof's
        # plays left out hides nothing from the search, so it is `among` them only when the caller says so.
        def raise_inputs(calls = [], among: coverage.left_out)
          return if among.empty?

          named = among.keys & calls
          *first, last = (named.empty? ? among.keys : named).map(&:to_s)
          "raise inputs: above #{Result.grouped(bounds.inputs)} in pinky.yml, since #{[*(first.join(", ") if first.any?), last].join(" and ")} " \
            "#{first.empty? ? "was" : "were"} tried in part."
        end

        # What a person reads of a search that stopped at its cap, on lines of its own, or nil when it didn't. It never
        # reads like a search that finished (RFC 0012, "A search that stops").
        def stopped_early
          return unless stopped?

          covered = Result.counted(steps_covered, "step")
          lines = ["stopped early: at #{Result.grouped(states)} states, before the search was finished"]
          if steps_covered.zero?
            lines << "  #{reached}"
            lines << "  Next: to look further, raise states: in pinky.yml."
          else
            lines << "  #{reached} Some of #{steps_covered + 1} steps were too."
            lines << "  Next: to look further, raise states: in pinky.yml."
            lines << "        If #{covered} #{steps_covered == 1 ? "is" : "are"} enough for this module, set steps: to " \
                     "#{steps_covered}, to claim only what was covered. The search then #{left_out.empty? ? "finishes" : "no longer stops early"}."
          end
          lines.join("\n")
        end

        private

        # How many inputs of a call were tried. The proof stops at the first run that it finds.
        def tried_of(called, count)
          some = "#{Result.grouped(bounds.inputs)} of #{Result.grouped(count)} inputs were tried"
          return "#{some}." if coverage.left_out.key?(called)

          "at most #{some} from one state, where the proof called it to look for a run that breaks a rule. The search itself left none out."
        end

        # What was checked, with which bounds. The proof's plays start from these states and reach none.
        def reached
          kinds = "with at most #{Result.counted(bounds.per_kind, "aggregate")} of each kind"
          kinds += " and #{FIELD_LIMITS}" if bounds.field_limits?
          tried = " with the inputs tried" if coverage.left_out.any?
          return "No step was covered: only some of the states reachable in 1 step#{tried} were checked, #{kinds}." if steps_covered.zero?

          "Every state reachable in up to #{Result.counted(steps_covered, "step")}#{tried} was checked, #{kinds}."
        end
      end

      # A run whose last step goes wrong, played again as plain Ruby. `kind` is :violation, when the step breaks a rule;
      # :error, when the app's own code fails in another way, such as decide giving something that isn't a list of
      # events or evolve raising; :unjustified_refusal, when a guard refuses a call that would break no rule with its
      # code; or :fault, when the replay doesn't give what the search saw. That is a bug in Pinky.
      # `rule` is the rule that a violation breaks, and `by` the operation or the flow that breaks it, which may be a part
      # of the last step. Both are nil for the rest.
      Finding = Data.define(:kind, :run, :message, :rule, :by)

      # What an accepted flow changes, by the search's ids: the state after of each aggregate it appended to or created,
      # and the events it gave each one, which are the whole event stream of one it created. The ones it created come last,
      # in the order of the parts.
      Change = Data.define(:states, :events) do
        # @implements Change

        # The system and its event streams after the flow, from the ones before it.
        def from(system, streams)
          [system.merge(states).freeze, streams.merge(events) { |_, before, added| [*before, *added].freeze }.freeze]
        end
      end

      # Searches the operations and the flows that the modules expose. Operations exposed to flows are only parts of flows (RFC
      # 0004, "Boundaries"), and a module's other constants are private. A listing is exposed too, but it decides nothing
      # and changes no state (RFC 0006), so it isn't a step.
      #
      # The block, if any, is given each state that is reached, with the steps that lead to it, the shortest runs first.
      # `watch` is told how far the search is, and what each call costs (Unwatched).
      def self.run(*modules, bounds: BOUNDS, watch: Unwatched, &reached)
        new(modules.flat_map { |mod| shown(mod, Operation) }, modules.flat_map { |mod| shown(mod, Flow) }, bounds, watch:).run(&reached)
      end

      # The modules in groups that are searched together: a module goes with every module that flows link it to, directly
      # or through others (RFC 0012, "One search per module"). A flow links its own module to the module of each of its
      # parts. An id field alone is no link. Each group, and the groups, keep the order the modules are given in. A part's
      # module that isn't among `modules` links nothing.
      def self.linked(modules)
        groups = modules.map { |mod| [mod] }
        modules.each do |mod|
          shown(mod, Flow).flat_map(&:parts).each do |part|
            home = modules.find { |other| other.name == part.operation.name.to_s.rpartition("::").first }
            next unless home

            joined = groups.select { |group| group.include?(mod) || group.include?(home) }
            next if joined.size < 2

            groups -= joined
            # Only one level: a module may expose a call named to_ary, which Ruby would call to look inside it (#310).
            groups << joined.flatten(1)
          end
        end
        groups.map { |group| modules.select { |mod| group.include?(mod) } }.sort_by { |group| modules.index(group.first) || 0 }
      end

      # What a module exposes of one kind, its operations or its flows, in the order it exposes them. Ruby's own order of
      # constants isn't the same on every version, and a search that stops early would reach other states (#238).
      def self.shown(mod, kind)
        # escape: a module says what a name stands for in a private method, as its calls do.
        home = _ = mod
        mod.exposes.map { |name| home.__send__(:_operation, name) }.select { |called| called < kind }
      end
      private_class_method :shown

      def initialize(operations, flows, bounds, watch: Unwatched)
        operations.each { |operation| Declaration.check(operation) }
        flows.each(&:plan)
        @operations = operations
        @flows = flows
        @bounds = bounds
        @watch = watch
        @attempts = Hash.new
        @played = Hash.new.compare_by_identity
        @flow_steps = Hash.new
        @recalled = Hash.new(0).compare_by_identity
        @weighed = Hash.new(0).compare_by_identity
        @forgotten = Set[].compare_by_identity
        @known = Hash.new
        @runs = Hash.new
        @chosen = Hash.new
        @kinds = [*operations, *flows.flat_map { |flow| flow.parts.map(&:operation) }].map(&:aggregate).uniq
        @record = Recorder.new(@kinds)
      end

      # A system state is every aggregate by its id, in the order they were created. Each level holds the states that
      # the shortest runs lead to, beside one of those runs and the event streams it gave them, from which a flow's store is
      # made. Every state of a level is explored before the next level, so the first run found is a shortest one.
      #
      # States are compared by value, and ids are counted in creation order. A known cost: two runs that create the
      # same aggregates in another order reach states that are equal up to renaming the ids, and they count as two. That
      # is safe, since both are explored, and it costs only time. #29's report per operation may show it.
      #
      # The bound on states holds as each one is reached, not once a level is built: a level can be far larger than the
      # one before it.
      #
      # A clock in another thread ends the check, with no answer, when one call of the app's code runs for more than
      # CALL_SECONDS (#475). What that code changed stays in this process, so nothing after it could be trusted.
      def run
        @found = {}
        @accepted = Set[]
        @calling = nil
        code = Thread.current
        clock = Thread.new { stop_late(code) }
        begin
          level = start
          seen = Set[level.first&.first]
          @bounds.steps.times do |covered|
            level = level.each_with_object(Array.new) do |(system, streams, steps), reached|
              explore(system, streams, steps) do |(after, kept), run|
                next if seen.include?(after)
                return result(seen.size, covered) if seen.size >= @bounds.states

                seen << after
                @watch.reached(seen.size, covered)
                yield after, run if block_given?
                reached << [after, kept, run]
              end
            end
          end
          @record.deeper unless level.empty?
          result(seen.size, @bounds.steps)
        ensure
          clock.kill.join
        end
      end

      # Every input that the bounds give for one flow: its own input, which asks for the id of each aggregate its parts
      # change (RFC 0008, "The DSL"). It isn't called when its parts would create more aggregates of a kind than the
      # bounds allow.
      def flow_calls(flow, system)
        created = flow.parts.select { |part| part.operation.verb == :creates }.map { |part| part.operation.aggregate }
        over = created.tally.select { |kind, count| system.keys.count { |id| id.kind == kind } + count > @bounds.per_kind }
        over.each_key { |kind| @record.full(flow, kind) }
        inputs(flow, flow.plan.input.fields, system, over.empty? ? [no_values] : no_calls)
      end

      # The calls that this search made with only some of their inputs so far.
      def left_out = coverage.left_out

      private

      def start = [[Hash.new.freeze, Hash.new.freeze, Array.new]]

      # `covered` is the last level completed: fewer than the bounds' steps only for a search that stopped.
      def result(states, covered)
        coverage = self.coverage
        Result.new(findings: @found.values, bounds: @bounds, states:, exhausted: covered == @bounds.steps && coverage.left_out.empty?,
                   steps_covered: covered, accepted: @accepted, coverage:)
      end

      def coverage = @record.coverage

      # Runs one call of the app's code, in the run `steps`, on the clock of `stop_late`.
      def timed(steps)
        @calling = [Unwatched.now + CALL_SECONDS, steps]
        yield
      ensure
        @calling = nil
      end

      def stop_late(code)
        loop do
          calling = @calling
          next sleep(1) unless calling

          left = calling.first - Unwatched.now
          next sleep(left) if left.positive?

          out_of_time(code, calling.last) if @calling.equal?(calling)
        end
      end

      def out_of_time(code, steps)
        run = steps.map { |step| "#{step.operation.name}(#{step.values.map { |name, value| "#{name}: #{value.inspect}" }.join(", ")})" }
        Prover::TimeLimit.no_answer(code, "ran for more than #{CALL_SECONDS} seconds in the search, in this run: " \
                                          "#{run.empty? ? "the empty system" : run.join(", then ")}. #{Prover::TimeLimit::BUSY}",
                                    "make that code end for every value that reaches it")
      end

      # Plays every step from `system`, the operations' and then the flows', keeps what goes wrong, and yields each state
      # that an accepted call leads to, with its event streams and its run, as soon as it is reached. Every flow step from
      # `system` is played on one store, seeded with those streams once, when the first flow step needs it (#77). It is
      # seeded inside play_flow, so that seeding which raises is a finding of that step, as it was before.
      def explore(system, streams, steps)
        scratch = unseeded
        changed = unchanged
        @operations.each do |operation|
          from = Unwatched.now
          given = calls(operation, system)
          given.each do |values|
            id, accepted = play(operation, system, streams, values, steps)
            next unless accepted

            # A call that leaves its aggregate as another call from this state already left it, or as it was, leads to
            # a state that is reached already: it is neither built nor looked up (#117).
            after = accepted.after
            id ||= Run.made(operation.aggregate, system.size + 1)
            afters = changed[id] ||= Set[system[id]].compare_by_identity
            next unless afters.add?(after)

            yield after(system, streams, id, accepted), taken(steps, operation, values)
          end
          @record.tried(operation, operation.input.fields, given)
          @watch.called(operation, given.size, Unwatched.now - from)
        end
        @flows.each do |flow|
          from = Unwatched.now
          given = flow_calls(flow, system)
          given.each do |values|
            run = taken(steps, flow, values)
            change = play_flow(flow, system, streams, values, run) { scratch ||= ScratchStore.new { |transaction| timed(steps) { seed(transaction, streams) } } }
            next unless change

            @accepted << flow
            yield change.from(system, streams), run
          end
          @record.tried(flow, flow.plan.input.fields, given)
          @watch.called(flow, given.size, Unwatched.now - from)
        end
      end

      # Every input that the bounds give for one operation, with its own id first unless it creates.
      def calls(operation, system)
        own = if operation.verb == :creates
                if system.keys.count { |id| id.kind == operation.aggregate } >= @bounds.per_kind
                  @record.full(operation, operation.aggregate)
                  no_calls
                else
                  [no_values]
                end
              else
                system.keys.select { |id| id.kind == operation.aggregate }.map { |id| { operation.id_name => id } }
              end
        inputs(operation, operation.input.fields, system, own)
      end

      # The calls to make on each of `ids`, with the values that each field is given, and no more inputs of each than the
      # bounds allow. A call that isn't made from this state left nothing out.
      def inputs(called, fields, system, ids)
        given = Inputs.new(fields.to_h { |field| [field.name, choices(called, field, system)] }, ids:, limit: @bounds.inputs, chosen: @chosen)
        @record.left_out(called, given.count) if given.left_out?
        @watch.trying(called, given.size, given.count)
        given
      end

      def no_values = {}

      # On no aggregate: the call isn't made from this state.
      def no_calls = Array.new

      # The steps with one more: a call of an operation or of a flow.
      def taken(steps, called, values) = [*steps, Run::Step.new(kind: :call, operation: called, values:)]

      # The one object that stands for every state equal to `state` in this search, so that two states are the same
      # object exactly when they are equal, and comparing them costs nothing.
      def known(state) = @known[state] ||= state

      # What the calls from one state have changed so far: nothing yet.
      def unchanged = {}

      # The system and its event streams once the aggregate at `id` is as an accepted call left it.
      def after(system, streams, id, accepted)
        [{ **system, id => accepted.after }.freeze, { **streams, id => [*streams[id], *accepted.events].freeze }.freeze]
      end

      # The values one field is given: its integers, the strings, or the ids of every aggregate there is, with one of each
      # kind that doesn't exist. A part's own id, which a flow asks for, is given the ids of its kind, with one that
      # doesn't exist.
      def choices(called, field, system)
        kind = field.kind
        if field.type != Id then @bounds.tries(field, called)
        elsif kind then [*system.keys.select { |id| id.kind == kind }, Run.missing(kind)]
        else [*system.keys, *@kinds.map { |known| Run.missing(known) }]
        end
      end

      # The id the call names, if any, and what the call does to its aggregate when it is accepted and isn't a read, or
      # nil.
      #
      # An operation is given one aggregate's state and its input, and nothing else of the system (RFC 0004: guards,
      # `decide`, `evolve` and rules are pure). So the same operation on the same state with the same input does the
      # same thing from every system state, and it is played once in a search (#117): the app's code runs, and what it
      # came to is kept. A call that went wrong was found then, by the shortest run, and playing it again would only
      # find the same thing by a longer one, which `found` drops.
      #
      # What the search reached (#26) is taken down when a call is played, and that is enough: it is kept in sets, and
      # everything a call adds to them follows from the call alone, or was added when the rest of the system was reached.
      # So a call that is known already would add nothing.
      def play(operation, system, streams, values, steps)
        id = values[operation.id_name]
        id = nil unless id.is_a?(Id)
        before = id && system.fetch(id)
        given = id ? values.except(operation.id_name) : values
        played = ((@played[operation] ||= Hash.new.compare_by_identity)[before] ||= Hash.new if remembers?(operation))
        return [id, played[given]] if played&.key?(given) && recalled(operation)

        outcome = accepted(operation, before, given, taken(steps, operation, values))
        played[given] = outcome if played
        forget(operation) { @played.delete(operation) }
        # Here, and not where the state is yielded: a call that leaves its aggregate as it was reaches no new state, and
        # its events may still take a line of the machine.
        @record.step(system, streams, after(system, streams, id || Run.made(operation.aggregate, system.size + 1), outcome)) if outcome
        [id, outcome]
      end

      # After this many calls of one operation or flow were played, the search looks at whether remembering them pays.
      WEIGHED_EVERY = 10_000

      # Whether the calls of this operation or flow are remembered. They are until `forget` says otherwise.
      def remembers?(called) = !@forgotten.include?(called)

      # Counts a call that was known already. Always true, so that it reads as a condition.
      def recalled(called)
        @recalled[called] += 1
        true
      end

      # Counts a call that was played, and every WEIGHED_EVERY of them weighs what remembering has saved. When fewer
      # calls were known than played, the search stops remembering this operation or flow, for good, and the block drops
      # what it kept: an app whose every state differs would keep every call it ever played, and never use one. It is
      # the same search either way, since a call that isn't remembered is played.
      def forget(called)
        return if @forgotten.include?(called)

        played = @weighed[called] += 1
        return unless (played % WEIGHED_EVERY).zero? && @recalled[called] < played

        @forgotten << called
        yield
      end

      # What the call does when it is accepted and isn't a read, or nil. What goes wrong is kept as a finding.
      def accepted(operation, before, given, steps)
        input = operation.input.new(**given)
        outcome = timed(steps) { Transition.new(operation).judge(before, input) }
        @record.refused(operation, outcome) if outcome.is_a?(Refusal)
        # A read changes no state, so no rule can make its refusal justified: its guards are played, and one that raises
        # or gives something other than true or false is still found, but its refusal isn't judged (#74).
        return if outcome.is_a?(Refusal) && operation.verb == :reads
        return judge(outcome, operation, before, input, steps) if outcome.is_a?(Refusal)
        return broke(outcome, operation, steps) if outcome.is_a?(Transition::Broken)

        # Before a read returns: it changes no state, and is accepted all the same (#26).
        @record.accepted(operation)
        return if operation.verb == :reads

        outcome.with(after: known(outcome.after))
      rescue Violation => e
        found(:error, steps, Run::Outcome.new(verdict: :error, code: nil, message: Run.said(e)))
      rescue Run::Failure => e
        found(:error, steps, Run.error(e))
      end

      # What the flow changes when it is accepted, or nil. The flow runs as production runs it, through FlowRun inside
      # Current.transaction, on the state's own scratch store, which the block gives: the search shares no store, and
      # never touches Current.store (#62). The scratch store keeps nothing of any transaction, so every flow step from
      # the state starts from its event streams, and what it changed is read inside the transaction (#77). A refused flow
      # leaves the state unchanged, and a refusal is judged against the part that gave it, with the state the flow had
      # reached, and against the flow's own rules.
      #
      # A flow sees the system only through the aggregates its parts load (RFC 0004: guards, `decide`, `evolve` and rules
      # are pure). So the same flow with the same input, on aggregates in the same states, does the same thing from every
      # system state, and it is played once in a search (#117), as an operation is (`play`): `@flow_steps` knows each
      # step played by what it loaded. The store is seeded first all the same, so that seeding which raises stays a
      # finding of this step.
      def play_flow(flow, system, streams, values, steps)
        caught(steps) do
          scratch = yield
          # A flow that creates counts its new ids from the size of the system, so it is known by that too.
          creates = flow.parts.any? { |part| part.operation.verb == :creates }
          played = ((@flow_steps[flow] ||= Hash.new)[[values, (system.size if creates)]] ||= Played.new if remembers?(flow))
          known = played&.from(system)
          next known.change if known && recalled(flow)

          reading = Reading.new(scratch.seeded.invert, system)
          change = caught(steps) { flow_change(flow, scratch, reading, values, steps) }
          played&.keep(reading.read, change)
          forget(flow) { @flow_steps.delete(flow) }
          # What it reached is taken down here, when it is played, as an operation's is (`play`).
          @record.step(system, streams, change.from(system, streams)) if change
          change
        end
      end

      # Keeps as a finding what the app's code raises in the block, and gives nil then.
      def caught(steps)
        yield
      rescue Transition::BrokenRule => e
        @record.broke(e.rules)
        found(:violation, steps, Run::Outcome.new(verdict: :violation, code: nil, message: e.message), rule: e.rule, by: e.by)
      rescue Violation => e
        found(:error, steps, Run::Outcome.new(verdict: :error, code: nil, message: Run.said(e)))
      rescue Run::Failure => e
        found(:error, steps, Run.error(e))
      end

      # What the flow changes when it is accepted, or nil, played on the state's scratch store. `reading` notes what it
      # loads.
      def flow_change(flow, scratch, reading, values, steps)
        ids = scratch.seeded
        input = flow.plan.input.new(**values.transform_values { |value| value.is_a?(Id) ? ids.fetch(value, value) : value })
        change = no_change
        refused = unjudged
        timed(steps) do
          Current.transaction(scratch) do |transaction|
            watched = reading.on(transaction)
            outcome = flow_run(flow).run(watched, input)
            if outcome.is_a?(FlowRun::Refused)
              @record.refused(outcome.part, outcome.refusal)
              refused = refusal(outcome, watched)
              next Answer.new(refusal: outcome.refusal)
            end

            change = read_back(transaction, ids.invert, reading.appended, outcome.created)
            Answer.new(value: outcome.value)
          end
        end
        # A replay of a finding opens a call of its own, so a refusal is judged once the flow's call has ended. A read
        # part's refusal is judged too, unlike a read called on its own (`play`): the flow call changes state, so the
        # flow's own rules can make it justified (#74).
        if refused
          named, part, before, judged, at = refused
          return judge(named, part, before, judged, steps, kept: kept(flow, scratch, reading, values, at, named.code, steps))
        end

        # A flow that changed something was accepted, and so was each of its parts (#26).
        @record.accepted(flow, *flow.parts.map(&:operation)) if change
        change
      end

      # The codes of every rule of the flow that it breaks with the part at `at` unguarded, if one names `code`: all of
      # them, so that the order rules are written in never changes a finding (#68). It is played as play_flow plays it, on
      # the state's scratch store, which keeps nothing of it, and `reading` notes what it loads too. If a part then refuses, the call is refused either way, so
      # the guard isn't too strict: `code` is kept and the refusal isn't judged, as `judge` doesn't judge an operation that
      # would be refused unguarded. If the flow raises, its rules justify nothing.
      def kept(flow, scratch, reading, values, at, code, steps)
        return no_codes unless flow.postconditions.any? { |rule| rule.refusal == code }

        ids = scratch.seeded
        input = flow.plan.input.new(**values.transform_values { |value| value.is_a?(Id) ? ids.fetch(value, value) : value })
        codes = no_codes
        timed(steps) do
          Current.transaction(scratch) do |transaction|
            run = flow_run(flow)
            outcome = run.play(reading.on(transaction), input, unguarded: at)
            codes = run.broken_rules(outcome, input).filter_map(&:refusal) if outcome.is_a?(FlowRun::Accepted)
            codes = [code] if outcome.is_a?(FlowRun::Refused)
            # The scratch store keeps nothing of it.
            Answer.new(value: {})
          end
        end
        codes
      rescue Violation, Run::Failure
        no_codes
      end

      def no_codes = Array.new

      # Writes the event streams in a scratch store's seeding transaction, in the order they were created, and gives the
      # store's id for each of the search's. Every event in the store names the store's ids, as the ones it appends will.
      def seed(transaction, streams)
        ids = Hash.new
        streams.each { |id, events| ids[id] = transaction.create(id.kind, renamed(events.first(1), ids)) }
        streams.each { |id, events| transaction.append(ids.fetch(id), renamed(events.drop(1), ids)) if events.size > 1 }
        ids.freeze
      end

      # What a refusal inside a flow is judged with: the part's refusal, named, the part, the state of its aggregate at
      # that point of the flow, from what the earlier parts appended, its input, and its place in the flow. Nil when the
      # part refused its input or found no aggregate, which no guard did.
      def refusal(refused, transaction)
        part = refused.part
        judged = attempt(part).judge(refused.given)
        return if judged.is_a?(Refusal)

        id, input = judged
        stream = id && transaction.load(id)
        [refused.named, part, stream && part.aggregate.evolve.fold(stream), input, refused.at] if stream || !id
      end

      # One attempt for each part that refuses, made once: making it checks the part's declaration, which doesn't change
      # during a search.
      # One run for each flow, made once, as its attempts are.
      def flow_run(flow) = @runs[flow] ||= FlowRun.new(flow)

      def attempt(part) = @attempts[part] ||= Attempt.new(part)

      # What a flow step has reached, or judges, before it is played: nothing yet. Each one is a method, as no_values is,
      # so that the variable it starts has its type.
      def no_change = nil
      def unjudged = nil
      def unseeded = nil
      def nothing_playing = nil

      # What the flow changed, by the search's ids: the aggregates it appended to, then the ones its parts created,
      # which are counted in the order of the parts, as a replay counts them. Each one's state is folded from its whole
      # event stream in the store, as the flow left it.
      def read_back(transaction, ids, appended, created)
        created.each { |id| ids[id] = Run.made(id.kind, ids.size + 1) }
        whole = [*appended.keys, *created].to_h { |theirs| [ids.fetch(theirs), renamed(transaction.load(theirs) || [], ids).freeze] }
        events = appended.to_h { |theirs, added| [ids.fetch(theirs), renamed(added, ids).freeze] }
        created.each { |theirs| events[ids.fetch(theirs)] = whole.fetch(ids.fetch(theirs)) }
        Change.new(states: whole.to_h { |id, stream| [id, known(fold(id, stream))] }.freeze, events: events.freeze)
      end

      def fold(id, events) = id.kind.evolve.fold(events) || raise(KeyError, "#{id} has no event stream")

      # The events with every id in them given by `ids`, the others as they are.
      def renamed(events, ids)
        events.map do |event|
          values = event.to_h
          next event unless values.any? { |_, value| value.is_a?(Id) && ids.key?(value) }

          event.class.new(**values.transform_values { |value| value.is_a?(Id) ? ids.fetch(value, value) : value })
        end
      end

      # The message is the one `run` raises, so that the replay gives it too.
      def broke(broken, operation, steps)
        @record.broke(broken.rules)
        message = broken.message(operation)
        found(:violation, steps, Run::Outcome.new(verdict: :violation, code: nil, message:), rule: broken.rule, by: operation)
      end

      # A refusal is justified when the call would have broken a rule that names the same code (RFC 0004, "Guards and
      # rules"): any rule it breaks, not only the first one written. The order rules are written in never changes a
      # finding (#68). A refusal inside a flow is judged in the same way, against the part that gave it, and is also
      # justified when `kept`, the codes of the flow's rules it would break, has its code (#74). The status guard is the
      # machine's own, so `unguarded` refuses with it as `run` does. A call that would fail in another way isn't reported
      # either: the guard keeps that bug out of every run.
      def judge(refusal, operation, before, input, steps, kept: no_codes)
        return if kept.include?(refusal.code)

        unguarded = begin
          timed(steps) { Transition.new(operation).unguarded(before, input) }
        rescue Violation, Run::Failure
          return
        end
        return if unguarded.is_a?(Refusal)
        return if unguarded.is_a?(Transition::Broken) && unguarded.codes.include?(refusal.code)

        found(:unjustified_refusal, steps, Run::Outcome.new(verdict: :refused, code: refusal.code, message: refusal.message))
      end

      # Keeps the first run that goes wrong in this way, which is the shortest, once its replay gives the same outcomes.
      def found(kind, steps, last, rule: nil, by: nil)
        run = Run.new(steps:)
        key = [kind, steps.last.operation, last.code, last.message]
        return if @found.key?(key)

        expected = [*Array.new(steps.size - 1) { Run::Outcome.new(verdict: :accepted, code: nil, message: nil) }, last]
        playing = nothing_playing
        replayed = run.replay { |_, at| playing = at }
        @found[key] = if replayed == expected
                        Finding.new(kind:, run:, message: message(kind, steps.last.operation, last, playing), rule:, by:)
                      else
                        Finding.new(kind: :fault, run:, message: fault(last, replayed.last), rule:, by:)
                      end
        nil
      end

      # An error in a flow names what was running, since a flow has no code of its own but its rules (#341).
      def message(kind, operation, last, playing)
        text = last.message.to_s
        if kind == :error && operation < Flow
          text = "#{operation} raised #{text}.\n#{Run::CORRECT}" unless text.include?("\nNext: ")
          # escape: the line above asked whether it is a flow.
          return Run.with_line(text, "It was raised #{FlowRun.place(_ = operation, playing)}.")
        end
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
