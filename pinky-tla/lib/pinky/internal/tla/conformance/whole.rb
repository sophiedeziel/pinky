# frozen_string_literal: true

require_relative "action"
require_relative "said"
require_relative "tries"

module Pinky
  module Internal
    module TLA
      module Conformance
        # A whole flow compared with its action by real calls, where a part of it isn't proved (RFC 0016, "Flows"): from every state of the
        # store that the search reached, and from states made from the rules, with the values that the search tries. The code plays through
        # FlowRun, on a store that holds every record of the start, and the spec's action is evaluated on the same records.
        #
        #   Whole.new(spec, kinds, flow, definition, tries).result # a Call::Result: :searched, or :open with what differs
        class Whole
          Agrees = Data.define(:refused)
          Differs = Data.define(:what)
          private_constant :Agrees, :Differs

          # A transaction with every record of a start. It keeps what is written, and gives the ids that a creating part makes in turn.
          class Kept
            attr_reader :states, :written

            def initialize(system, fresh)
              @states = system.dup
              @fresh = fresh.dup
              @written = []
            end

            def load(id) = @states[id]&.then { |state| Call::Kept::Stream.new(state:) }
            def made?(id) = id != Run.missing(id.kind)
            def list(_kind) = raise(ArgumentError, "a flow goes over no records")

            def append(id, events)
              @states[id] = id.kind.evolve.fold(events, from: @states[id]) || raise(ArgumentError, "#{id} has no state")
              @written |= [id]
            end

            def create(kind, events) = (@fresh.shift || raise(ArgumentError, "no id left for #{kind}")).tap { |id| append(id, events) }
          end

          # `kinds` has the aggregate of each variable of the spec, and `starts` the aggregates that the module's start states have records of.
          def initialize(spec, kinds, flow, definition, tries, starts: kinds.values.compact.uniq)
            @root = spec.root
            @kinds = kinds
            @flow = flow
            @definition = definition
            @tries = tries
            @starts = starts
            @text = Contents::Text.new(spec)
            @evaluator = Evaluator.new(spec, constants: ids)
            @run = FlowRun.new(flow)
          end

          # Call::Result, with nil when the spec takes what no call gives, so that nothing can be compared.
          def result
            @action = Action.new(@text, @root, @definition)
            # escape: an empty hash doesn't say what it will hold.
            different = {} #: Hash[String, Tries::Played]
            # escape: the same for a list.
            agrees = [] #: Array[Agrees]
            bound = Proof::Ending.refused do
              @tries.each_call(@flow, @starts) do |played|
                case found = tried(played)
                when Agrees then agrees |= [found]
                # A call with a run that leads to it shows a difference best.
                when Differs then different[found.what] = played if !different.key?(found.what) || (played.run && !different.fetch(found.what).run)
                end
              end
            end
            reasons = different.map { |what, played| played.run ? what : "#{what}, from a state made from the rules that no run of the search reaches: #{said(played.start.system)}, with #{values(played)}" }
            reasons << "none of the calls of the whole flow got through, so nothing was compared" if reasons.empty? && agrees.none? { |one| one.refused.nil? }
            Call::Result.new(status: reasons.empty? ? :searched : :open, reasons:, notes: [], paths: 0, searched: bound, run: different.values.filter_map(&:run).first)
          rescue NoAnswer => e
            open(e.message)
          rescue Evaluator::Unfollowed => e
            open("Pinky can't work out what the spec says of a real call of the whole flow: it asks for #{e.message}")
          end

          private

          def open(reason) = Call::Result.new(status: :open, reasons: [reason], notes: [], paths: 0)

          # The sets of ids of each aggregate, which only say whether they have an id: any of its kind, and one in no record elsewhere.
          def ids
            @kinds.each_value.compact.uniq.flat_map do |kind|
              name = "#{Connection.owned(kind).home == @root.name ? "" : "#{Connection.owned(kind).home}_"}#{Export::Names.short(kind)}Ids"
              missing = Run.missing(kind)
              [[name, only { |id| id.is_a?(Id) && id.kind == kind && id != missing }], ["#{name}_elsewhere", only { |id| id == missing }]]
            end.to_h
          end

          def only(&) = Evaluator::Values::Group.new(-> { raise Evaluator::Unfollowed, "every id" }, &)

          # What one real call comes to. Whatever the code raises is a difference: production raises it too.
          def tried(played)
            system = played.start.system
            fresh = fresh(system)
            kept = Kept.new(system, fresh.values)
            input = @flow.plan.input.judge(played.values)
            outcome = input.is_a?(Refusal) ? input : Current.judging { @run.play(kept, input) }
            code = outcome.refusal.code if outcome.is_a?(FlowRun::Refused)
            code = outcome.code if outcome.is_a?(Refusal)
            against(played, fresh, code, kept)
          rescue Evaluator::Unfollowed, NoAnswer
            raise
          rescue Evaluator::Unevaluated, Evaluator::Values::Unclear, Violation, Run::Failure => e
            Differs.new(Said.outcome(Prover::Raised.new(e, nil)))
          end

          # The id that each part that creates makes, by the name that the flow gives it, as a store would count them.
          def fresh(system)
            creating = @flow.parts.select { |part| part.operation.verb == :creates }
            creating.each_with_index.to_h { |part, at| [part.id_name, Run.made(part.operation.aggregate, system.size + at + 1)] }
          end

          # What the spec says of the same call.
          def against(played, fresh, code, kept)
            system = played.start.system
            given = @definition.parameters.to_h do |name|
              plain = name.sub(/__\d+\z/, "").to_sym
              [name, played.values.fetch(plain) { fresh.fetch(plain) { raise NoAnswer.new("#{@root.name}.tla:#{@definition.line}: #{@definition.name} takes #{name}, which no call of #{@flow} gives.", "take only the flow's input, and the ids that its parts create.") } }]
            end
            # The store is known whole: every id that the call, or a record, can name and that has no record has none.
            named = [*played.values.values, *system.values.flat_map { |state| state.class.fields.map { |field| state.instance_variable_get(:"@#{field.name}") } }]
            absent = [*named.filter_map { |value| value if value.is_a?(Id) }, *fresh.values, *@starts.map { |kind| Run.missing(kind) }].reject { |id| system.key?(id) }.uniq
            was = @text.modules.flat_map { |unit| unit.variables.keys }.uniq.to_h { |name| [name, store(@kinds[name], system, absent)] }
            refused = @action.conditions.index { |one| !true?(one.body, was, names(one.names, one.outer, was, given)) }
            label = @action.conditions.fetch(refused).label if refused
            return code&.name == label ? Agrees.new(refused: label) : Differs.new("the code #{word(code)}, and the spec #{word(label)}") if refused

            ways = @action.ways.select { |way| way.conditions.all? { |one| true?(one, was, given) } }
            return Differs.new("the code #{word(code)}, and the spec says nothing of this call") if ways.empty?
            return Differs.new("the code #{word(code)}, and the spec allows it") if code

            after = was.to_h { |name, before| [name, written(before, @kinds[name], kept)] }
            same = ways.any? { |way| way.values.all? { |name, value| Evaluator::Values.same?(@evaluator.evaluate(value, before: was, given:), after.fetch(name)) } }
            same ? Agrees.new(refused: nil) : Differs.new("the state after isn't the spec's (line #{@definition.line})")
          end

          # Every record of the kind, and nothing for the ids that the call gives and no record has.
          def store(kind, system, absent)
            records = system.select { |id, _| kind && id.kind == kind }.transform_values { |state| Said.record(state) }
            Evaluator::Store.new(records, missing: kind ? absent : [])
          end

          # The store with what the call wrote to records of the kind.
          def written(before, kind, kept)
            kept.written.select { |id| id.kind == kind }.reduce(before) do |store, id|
              record = Said.record(kept.states.fetch(id))
              store.has?(id) ? store.put(id, record) : store.over(Evaluator::Values::Function.new({ id => record }))
            end
          end

          def word(code) = code ? "refuses with :#{code}" : "accepts"
          def true?(condition, was, given) = Evaluator::Values.truth(@evaluator.evaluate(condition, before: was, given:))

          # What the names of a called definition stand for, worked out where it is called.
          def names(given, outer, was, own)
            return own unless given

            around = names(outer&.given, outer&.outer, was, own)
            given.transform_values { |one| @evaluator.evaluate(one, before: was, given: around) }
          end

          def said(system) = system.map { |id, state| "#{Export::Names.short(id.kind)} #{described(state)}" }.join("; ").then { |text| text.empty? ? "no record" : text }
          def described(state) = Said.record(state).pairs.map { |name, value| "#{name} #{value.inspect}" }.join(", ")
          def values(played)
            given = played.values
            return "no input" if given.empty?

            given.map { |name, value| "#{name} #{value.is_a?(Id) ? id(value, played.start.system) : value.inspect}" }.join(", ")
          end

          def id(value, system) = system.key?(value) ? "the id of that #{Export::Names.short(value.kind)}" : "an id of no record"
        end
      end
    end
  end
end
