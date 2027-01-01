# frozen_string_literal: true

require_relative "said"
require_relative "tries"
require_relative "whole"

module Pinky
  module Internal
    module TLA
      module Conformance
        # The rules of a spec about several aggregates, compared one step at a time (RFC 0016, "Conformance"): a rule about a state that
        # reads more than one variable, a rule about a step over several, and the postcondition of a flow. From each start state of the
        # module (Tries#starts_of), every call that writes a record of the spec is played once, and each rule is asked of the state before
        # and the state after. Every row shares those states and calls, so a rule that rests on another one was tried on the same ones.
        #
        #   across = Across.new(spec, modules, tries)
        #   row = across.state(item, definition) # also step and ensures: each gives what gives its Rules::Row, once all of them are asked
        #
        # A state made from the rules is a start only where the rules about a state that are compared here hold: a requirement that is
        # design only isn't asked here, so it never limits them, and one that is open doesn't either (RFC 0016).
        class Across
          # A rule to ask. `form` is :state, :step or :ensures, `holds` says what it comes to for a step, and `flow` is the flow of a postcondition.
          Asked = Data.define(:item, :form, :holds, :flow)
          # What broke a rule: what a person reads, the run that leads to it, or nil from a state made from the rules.
          Broke = Data.define(:what, :run)
          # One call from a start: what it is, its input, the state after or nil when it is refused, and the ids that it creates or that its
          # parts answer, by the names that the call gives them.
          Step = Data.define(:called, :played, :after, :fresh)
          private_constant :Asked, :Broke, :Step

          UNCONFIRMED = "It is unconfirmed: the code may be wrong there, or a requirement is missing that says no run gets there."
          NEXT = "Next: if a run can reach that state, correct the code. If none can, a person writes the requirement that says so (RFC 0016)."
          UNTOLD = "Pinky can't tell whether it checks anything"
          private_constant :UNCONFIRMED, :NEXT, :UNTOLD

          def initialize(spec, modules, tries)
            @spec = spec
            @text = Contents::Text.new(spec)
            @code = Code.new(spec, modules)
            @tries = tries
            @evaluator = Evaluator.new(spec, constants: Whole.constants(spec.root, @code.kinds))
            @variables = @text.modules.flat_map { |unit| unit.variables.keys }.uniq
            # escape: an empty list doesn't say what it will hold.
            @asked = [] #: Array[Asked]
          end

          # The variables of the spec that a definition reads, directly or not.
          def self.read(text, definition) = text.reach([definition]).flat_map { |one| text.nodes(one) }.filter_map { |node| node.value.to_s if %i[variable primed].include?(node.form) }.uniq

          # A rule about a state.
          def state(item, definition)
            unit = @text.unit(definition).name
            ask(item, :state, nil) { |_before, after, _step| @evaluator.evaluate(definition.body, unit:, before: after) }
          end

          # A rule about a step, [][A]_v: A holds, or nothing in v changed. Raises RuleForm::Unlisted for another form.
          def step(item, definition)
            unit = @text.unit(definition)
            actions = actions(definition.body, unit, [definition])
            ask(item, :step, nil) { |before, after, _step| actions.all? { |action, at| Evaluator::Values.truth(@evaluator.evaluate(action, unit: at, before:, after:)) } }
          end

          # The postcondition of a flow: its variables before and after, then its ids and its input by their names in the flow.
          def ensures(item, definition, flow)
            unit = @text.unit(definition).name
            ask(item, :ensures, flow) do |before, after, step|
              step or raise ArgumentError, "a postcondition is asked of a call"
              given = definition.parameters.to_h do |name|
                plain = name.sub(/__\d+\z/, "")
                variable, time = plain.match(/\A(.+)_(before|after)\z/)&.captures
                next [name, time == "before" ? before.fetch(variable) : after.fetch(variable)] if variable && @variables.include?(variable)

                [name, step.played.values.fetch(plain.to_sym) { step.fresh.fetch(plain.to_sym) { Evaluator::Values.unclear("#{plain}, which no call of #{flow} gives") } }]
              end
              @evaluator.evaluate(definition.body, unit:, given:)
            end
          end

          private

          def ask(item, form, flow, &holds)
            @asked << Asked.new(item:, form:, holds:, flow:)
            at = @asked.size - 1
            -> { rows.fetch(at) }
          end

          # Each [][A]_v of a rule about steps, as A \/ UNCHANGED v, and the module where it is written. It may be several, joined with /\, or
          # named by another definition.
          def actions(expression, unit, from)
            return expression.parts.flat_map { |part| actions(part, unit, from) } if expression.form == :operator && expression.value == "/\\"

            if expression.form == :call && @text.shares?(unit, expression.value.to_s)
              found = @text.find(unit, expression.value.to_s)
              return actions(found.body, @text.unit(found), [*from, found]) if found && found.parameters.empty? && from.none? { |one| one.equal?(found) }
            end
            raise RuleForm::Unlisted.new("it isn't [][…]_v", unit: unit.name, line: expression.line) unless expression.form == :always

            action, kept = expression.parts
            raise ArgumentError, "[][…]_v without its parts" unless action && kept

            unchanged = Spec::Expression.new(form: :unchanged, value: nil, parts: [kept], definitions: [], line: expression.line)
            [[Spec::Expression.new(form: :operator, value: "\\/", parts: [action, unchanged], definitions: [], line: expression.line), unit.name]]
          end

          # The Rules::Row of each rule asked, in the order they were asked.
          def rows
            @rows ||= begin
              play
              compared = (0...@asked.size).select { |at| @asked.fetch(at).form == :state && !@failed.key?(at) }
              # A rule that breaks limits no start: those that started from it are asked again without it (RFC 0016).
              loop do
                open = compared.select { |at| breaks(at, compared).any? }
                break if open.empty?

                compared -= open
              end
              @asked.each_index.map { |at| row(at, compared) }.freeze
            end
          end

          # Plays every call that writes a record of the spec, from each start, and asks each rule of each step that it accepts.
          def play
            @starts = @tries.starts_of(@code.starts)
            @place = @starts.each_with_index.to_h { |start, at| [start, at] }.compare_by_identity
            # escape: an empty hash doesn't say what it will hold.
            @broke = Hash.new { |all, at| all[at] = {} } #: Hash[Integer, Hash[Integer, Broke]]
            # escape: the same.
            @failed = {} #: Hash[Integer, String]
            # The calls tried and accepted from each start, by what was called: a postcondition counts those of its flow alone.
            # escape: the same, and an operation or a flow share no type.
            @tried = Hash.new(0) #: Hash[[Integer, untyped], Integer]
            # escape: the same.
            @accepted = Hash.new(0) #: Hash[[Integer, untyped], Integer]
            # escape: the same.
            @truths = {} #: Hash[Array[untyped], bool]
            # escape: the same, of the calls that had more than the budget.
            @capped = [] #: Array[untyped]
            # When the search found all its states, a state made from the rules adds none that a run within its limits reaches.
            every = @every = @tries.every_state?
            @bounds = Proof::Ending.refused do
              @code.writers.map do |called|
                bound = @tries.each_call(called, @code.starts, made: !every) { |played| take(Step.new(called:, played:, after: nil, fresh: {})) }
                @capped << called if bound.tried < bound.calls
                bound
              end
            end
          end

          def take(step)
            start = @place.fetch(step.played.start)
            @tried[[start, step.called]] += 1
            done = played(step)
            after = done&.after or return false

            @accepted[[start, step.called]] += 1
            @asked.each_with_index do |asked, at|
              next if asked.flow && asked.flow != done.called
              next if @broke[at].key?(start) || @failed.key?(at)

              @broke[at][start] = broke("an accepted call of #{done.called} breaks it", done.played) unless holds?(at, done.played.start.system, after, done)
            end
            true
          rescue Violation, Run::Failure => e
            what = Said.outcome(Prover::Raised.new(e, nil))
            place = @place.fetch(step.played.start)
            @asked.each_index { |at| @broke[at][place] ||= broke(what, step.played) if !@asked.fetch(at).flow || @asked.fetch(at).flow == step.called }
            false
          end

          # The step once the code played it, with the state after, or nil for a call that is refused.
          def played(step)
            system = step.played.start.system
            called = step.called
            fresh = fresh(called, system)
            kept = Whole::Kept.new(system, fresh.values)
            answered = Current.judging { called < Pinky::Flow ? flow(called, kept, step.played.values) : operation(called, kept, step.played.values) }
            step.with(after: kept.states.freeze, fresh: { **answered.select { |_, value| value.is_a?(Id) }, **fresh }) if answered
          end

          # What a flow's parts answered, by the flow's names, or nil when one refused.
          def flow(called, kept, values)
            # escape: only a flow is played here.
            flow = called #: singleton(Pinky::Flow)
            input = flow.plan.input.judge(values)
            return if input.is_a?(Refusal)

            outcome = FlowRun.new(flow).play(kept, input)
            outcome.value if outcome.is_a?(FlowRun::Accepted)
          end

          # What an operation answered, or nil when it refused.
          def operation(called, kept, values)
            attempt = Attempt.new(called)
            judged = attempt.judge(values)
            return if judged.is_a?(Refusal)

            id, input = judged
            done = attempt.run(kept, id, input)
            done.value unless done.is_a?(Refusal)
          end

          # The id that each part that creates makes, by the name that the call gives it, as a store would count them.
          def fresh(called, system)
            operations = called < Pinky::Flow ? called.parts.map { |part| [part.id_name, part.operation] } : [[called.id_name, called]]
            operations.select { |_, one| one.verb == :creates }.each_with_index.to_h { |(name, one), at| [name, Run.made(one.aggregate, system.size + at + 1)] }
          end

          # What a rule says of a step, once for each state before and after: a rule about a state is asked of the state after alone. What
          # Pinky can't evaluate leaves the rule open.
          def holds?(at, before, after, step)
            asked = @asked.fetch(at)
            key = case asked.form
                  when :state then [at, after]
                  when :step then [at, before, after]
                  else [at, before, after, step&.played&.values]
                  end
            return @truths.fetch(key) if @truths.key?(key)

            @truths[key] = Current.judging { Evaluator::Values.truth(asked.holds.call(stores(before), stores(after), step)) }
          rescue Evaluator::Unevaluated, Evaluator::Values::Unclear => e
            @failed[at] ||= Said.outcome(Prover::Raised.new(e, nil))
            true
          rescue Evaluator::Unfollowed => e
            @failed[at] ||= "Pinky can't work out what the spec says of a real step: it asks for #{e.message}"
            true
          end

          # Whether a rule about a state holds at a start.
          def before?(at, start) = holds?(at, start.system, start.system, nil)

          # Every variable of the spec, with every record of its aggregate in the system: a start is the whole store. One whose aggregate the
          # code doesn't have is left out, so a rule that reads it has no value.
          def stores(system)
            @variables.filter_map do |name|
              kind = @code.kinds[name] or next
              [name, Evaluator::Values::Function.new(system.select { |id, _| id.kind == kind }.transform_values { |state| Said.record(state) })]
            end.to_h
          end

          def broke(what, played)
            return Broke.new(what:, run: played.run) if played.run

            Broke.new(what: "#{what}, from a state made from the rules that no known run reaches: #{Said.system(played.start.system)}, with #{Said.input(played.values, played.start.system)}. #{UNCONFIRMED}\n#{NEXT}", run: nil)
          end

          # The starts that a rule is asked from: each state that a run reaches, and each one made from the rules where every one of `compared`
          # holds, and a rule about a state itself. None is made when the search found all its states.
          def from(at, compared)
            asked = @asked.fetch(at)
            holding = asked.form == :state ? [*compared, at].uniq : compared
            @starts.each_index.select { |start| @starts.fetch(start).steps || (!@every && holding.all? { |one| before?(one, @starts.fetch(start)) }) }
          end

          # What breaks a rule from the starts that it is asked from, the first of each, with those from a run first. A rule about a state that
          # doesn't hold where a run of the search gets is broken there.
          def breaks(at, compared)
            starts = from(at, compared)
            state = @asked.fetch(at).form == :state
            found = starts.filter_map do |one|
              start = @starts.fetch(one)
              steps = start.steps
              Broke.new(what: "a run of the search reaches a state that breaks it", run: Run.new(steps:)) if state && steps && !before?(at, start)
            end
            found += starts.filter_map { |one| @broke[at][one] }
            found.sort_by { |one| one.run ? 0 : 1 }.uniq(&:what)
          end

          def row(at, compared)
            asked = @asked.fetch(at)
            item = asked.item
            open = Rules::Row.new(name: item.name, unit: item.unit, status: :open, reasons: [], notes: [], checks_nothing: :untold, rests_on: [], line: item.line, paths: 0)
            failed = @failed[at]
            return open.with(reasons: [failed]) if failed

            starts = from(at, compared)
            calls = asked.flow ? [asked.flow] : @code.writers
            tried = starts.sum { |one| calls.sum { |called| @tried[[one, called]] } }
            made = starts.count { |one| !@starts.fetch(one).steps }
            accepted = starts.sum { |one| calls.sum { |called| @accepted[[one, called]] } }
            bound = Tries::Bound.new(tried:, calls: tried, compared: accepted, search: @tries.search, reached: starts.size - made, made:)
            found = breaks(at, compared)
            return open.with(reasons: found.map(&:what), searched: bound, run: found.filter_map(&:run).first) if found.any?
            return open.with(reasons: ["none of the calls tried got through, so nothing was compared"], searched: bound) if accepted.zero?

            rests = rests_on(at, compared)
            rested = "it rests on #{rests.join(", ")}, which #{rests.one? ? "was" : "were"} taken as true of each state made from the rules" if rests.any?
            # The rules of the code that each state made from the rules keeps.
            rules = made.positive? ? @code.starts.flat_map(&:invariants).uniq : open.rests_on
            open.with(status: :searched, notes: [said(bound, calls.intersect?(@capped), whose(asked.flow)), *rested, UNTOLD], rests_on: rules, searched: bound)
          end

          # The other rules that left out a state made from the rules for this one.
          def rests_on(at, compared)
            made = @starts.reject(&:steps)
            (compared - [at]).select { |one| made.any? { |start| !before?(one, start) } }.map { |one| @asked.fetch(one).item.name }
          end

          # How far it went. "Every run" only when the search found all its states, and every call from each of them was tried (#182, 3a).
          def said(bound, capped, whose)
            search = @tries.search
            kinds = "#{search.bounds.per_kind} of each kind and #{search.bounds.values == :field_limits ? Internal::Search::FIELD_LIMITS : "a few sample values per field"}"
            return "every run within these limits: #{kinds}. The search found all its #{Levels.grouped(search.states)} states, and from each one every call #{whose} was tried" if bound.made&.zero? && @tries.every_state? && !capped

            "one step from #{Levels.grouped((bound.reached || 0) + (bound.made || 0))} states, #{Levels.grouped(bound.tried)} calls #{whose}: #{Levels.grouped(bound.reached || 0)} states that a run of the search reaches, " \
              "and #{Levels.grouped(bound.made || 0)} made from the rules. It doesn't cover every run: #{Levels::Search.of(search).words}"
          end

          # Which calls a row covers: those of one flow, or every call that writes a record of the spec, of this module and of the others. What
          # the spec's Environment says of anything else, such as what is in Outside, isn't among them.
          def whose(flow)
            return "of #{Export::Names.short(flow)}" if flow

            others = @code.writers.reject { |one| @code.own.value?(one) }
            others.empty? ? "of this module" : "of this module and of other modules (#{Levels.grouped(others.size)} #{others.one? ? "call" : "calls"} of theirs that write a record of this spec)"
          end
        end
      end
    end
  end
end
