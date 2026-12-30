# frozen_string_literal: true

require "pinky/internal/proof"
require_relative "../evaluator/followed"
require_relative "action"

module Pinky
  module Internal
    module TLA
      module Conformance
        # One operation compared with its action, for every state that the module's rules allow and every value that can be asked (RFC 0016,
        # "Conformance", part 2). Production's own Attempt says what the code does.
        #
        #   call = TLA::Conformance::Call.new(spec, { "sailing" => Crossings::Sailing }, Crossings::Board, definition, solver)
        #   call.result # done and proved, or open with what differs
        #
        # Raises NoAnswer for an action that can't be taken where no condition with a label is false: it doesn't say how to refuse.
        class Call
          # `status` is :done, for every value, or :open. `reasons` has what differs or what nobody could follow, and `notes` what is worth
          # knowing of a call that is done: a condition that never refuses, and another state that the spec allows.
          Result = Data.define(:status, :reasons, :notes, :paths)

          # What one path comes to. Both do the same: `refused` is the place of the condition that refuses, or nil for an accepted call, and
          # `more` is whether the spec also allows another state. Or they differ. Or the spec doesn't say how it refuses the call.
          Agrees = Data.define(:refused, :more)
          Differs = Data.define(:what)
          Unsaid = Data.define
          private_constant :Agrees, :Differs, :Unsaid

          # A transaction with one record, or none. It keeps what is written.
          class Kept
            # The events that lead to a state: none has to be known.
            Stream = Data.define(:state) do
              # @implements Stream

              def reduce(_) = state
            end

            attr_reader :written

            def initialize(state, made, fresh)
              @state = state
              @made = made
              @fresh = fresh
              @written = []
            end

            def load(_id) = @state&.then { |state| Stream.new(state:) }
            def made?(_id) = @made
            def append(id, events) = @written << [id, events]
            def create(_kind, events) = @fresh.tap { |id| append(id, events) }
            def list(_kind) = raise(ArgumentError, "an operation goes over no records")
          end

          # `kinds` has the aggregate of each variable of the spec.
          def initialize(spec, kinds, operation, definition, solver)
            @root = spec.root
            @kinds = kinds
            @operation = operation
            @definition = definition
            @text = Contents::Text.new(spec)
            @solver = solver
            @variable = kinds.key(operation.aggregate) || raise(ArgumentError, "no variable for #{operation.aggregate}")
            @own = Internal.id(operation.aggregate, "own")
            @elsewhere = Internal.id(operation.aggregate, "elsewhere")
            @other = Internal.id(Aggregate, "other")
            @evaluator = Evaluator::Followed.new(spec, constants: ids)
          end

          def result
            unwritten = @text.marks_in(@definition.body, @root).select { |mark| mark.word == "NotFollowed" }
            return Result.new(status: :open, reasons: unwritten.map { |mark| "a person still has to write what the export couldn't follow: #{mark.said} (#{mark.unit}.tla:#{mark.line})" }, notes: [], paths: 0) if unwritten.any?

            others = other_inputs
            return Result.new(status: :open, reasons: [others], notes: [], paths: 0) if others

            @action = Action.new(@text, @root, @definition)
            @agrees = []
            @different = []
            @open = []
            @paths = 0
            places.each { |id, status| follow(id, status) }
            reasons = (@different + @open).uniq
            reasons << "no call got through, so nothing was compared" if reasons.empty? && @agrees.none? { |one| one.refused.nil? }
            Result.new(status: reasons.empty? ? :done : :open, reasons:, notes: reasons.empty? ? notes : [], paths: @paths)
          end

          private

          def creates? = @operation.verb == :creates

          # Declared has a row for each input that only one of them has. A module that is half built keeps its other rows.
          def other_inputs
            theirs = @definition.parameters.map { |name| plain(name) }
            ours = [@operation.id_name, *@operation.input.fields.map(&:name)]
            "the spec takes #{theirs.join(", ")}, and the code takes #{ours.join(", ")}, so nothing was compared" if theirs.sort != ours.sort
          end

          # A name that TLA+ has already gets a number: capacity__2.
          def plain(name) = name.sub(/__\d+\z/, "").to_sym

          # The ids that a caller can give, each with the status of its record. One from another store has none.
          def places
            return [[@own, nil]] if creates?

            [*(@operation.aggregate.machine&.statuses || [nil]).map { |status| [@own, status] }, [@elsewhere, nil], [@other, nil]]
          end

          # The sets of ids of each aggregate, which only say whether they have an id.
          def ids
            @kinds.each_value.flat_map do |kind|
              name = "#{Connection.owned(kind).home == @root.name ? "" : "#{Connection.owned(kind).home}_"}#{Export::Names.short(kind)}Ids"
              own = operation_kind?(kind)
              [[name, only { |id| own && id == @own }], ["#{name}_elsewhere", only { |id| own && id == @elsewhere }]]
            end.to_h
          end

          def operation_kind?(kind) = kind.equal?(@operation.aggregate)
          def only(&) = Evaluator::Values::Group.new(-> { raise Evaluator::Unfollowed, "every id" }, &)

          def follow(id, status)
            # The state's limits are asked first, so that its rules are asked only of states within them: that is far fewer paths.
            state = Proof::Unknowns.new("state", id == @own && !creates? ? @operation.aggregate.fields : [])
            # Any value that can be asked, also one that is refused.
            input = Proof::Limited.new("input", @operation.input.fields)
            limits = input.limits(declared: false)
            assumed = id == @own && !creates? ? Proof::Assumed.of(@operation.aggregate, status, @solver) : Proof::Assumed::NOTHING
            paths = @evaluator.paths(*state.names, *input.names) do |*integers|
              Proof::Ending.watched { Current.judging { compare(id, status, state, input, assumed, integers) } }
            end
            @paths += paths.size
            paths.each { |path| settle(path.with(conditions: limits + path.conditions)) }
          end

          def compare(id, status, state, input, assumed, integers)
            fields = state.symbolic(integers.first(state.names.size)) or return
            before = Proof.state(@operation.aggregate, fields, status) if id == @own && !creates?
            return if before && !assumed.allow?(before)

            values = input.symbolic(integers.drop(state.names.size)) or return
            judge(id, before, values)
          end

          # What a path comes to counts only when some values take it.
          def settle(path)
            outcome = path.outcome
            return if outcome.is_a?(Prover::Returned) && nil.equal?(outcome.value)
            # Where both do the same, no value can show a difference. Z3 only says once that some call gets there.
            return if outcome.is_a?(Prover::Returned) && @agrees.any? { |one| one == outcome.value }

            answer = @solver.ask(path.conditions, path.unknowns)
            return if answer.is_a?(Prover::Unsatisfiable)
            return @open << answer.message if answer.is_a?(Prover::Unsettled)
            return @open << said(outcome) unless outcome.is_a?(Prover::Returned)

            case found = outcome.value
            when Agrees then @agrees << found
            when Differs then @different << "#{found.what}, #{shown(answer.model)}"
            else no_answer
            end
          end

          def shown(model)
            known = model.reject { |name, _| name.end_with?(", its characters") }
            known.empty? ? "for any call" : "for example with #{known.map { |name, value| "#{name} #{value}" }.join(", ")}"
          end

          def said(outcome)
            return "Pinky can't follow it: #{outcome.reason}, at #{outcome.location}" if outcome.is_a?(Prover::NoTranslation)

            error = outcome.error if outcome.is_a?(Prover::Raised)
            return "the spec has no value there: #{error.message}, at #{error.unit}.tla:#{error.line}" if error.is_a?(Evaluator::Unevaluated)

            "the code raises #{error.class}: #{error&.message.to_s.lines.first.to_s.strip}"
          end

          def judge(id, before, values)
            attempt = Attempt.new(@operation)
            kept = Kept.new(before, id == @own, @own)
            fits = attempt.fits?(creates? ? values : { @operation.id_name => id, **values })
            done = attempt.run(kept, (id unless creates?), @operation.input.new(**values)) if fits
            code = fits ? (done.code if done.is_a?(Refusal)) : :invalid_input
            return Differs.new("the code refuses with :#{code}, and has written something") if code && kept.written.any?
            # An id of another kind is no value of the spec's, so the spec isn't asked (RFC 0016, "The numbers allowed, compared and tried").
            return code == :invalid_input ? nil : Differs.new("the code takes an id of another kind") if id == @other

            against(id, before, values, code, (done if done.is_a?(Attempt::Done)))
          end

          # What the spec says of the same call.
          def against(id, before, values, code, done)
            was = @text.modules.flat_map { |unit| unit.variables.keys }.to_h { |name| [name, Evaluator::Store.new({})] }
            was[@variable] = before ? Evaluator::Store.new({ id => record(before) }) : Evaluator::Store.new({}, missing: [id])
            given = @definition.parameters.to_h { |name| [name, asked(name, id, values)] }
            refused = @action.conditions.index { |one| !true?(one.body, was, names(one.names, one.outer, was, given)) }
            label = @action.conditions.fetch(refused).label if refused
            return code&.name == label ? Agrees.new(refused:, more: false) : Differs.new("the code #{word(code)}, and the spec #{word(label)}") if refused

            ways = @action.ways.select { |way| way.conditions.all? { |one| true?(one, was, given) } }
            return Unsaid.new if ways.empty?
            return Differs.new("the code #{word(code)}, and the spec allows it") unless done

            record = record(done.after)
            after = was.merge(@variable => before ? was.fetch(@variable).put(id, record) : was.fetch(@variable).over(Evaluator::Values::Function.new({ id => record })))
            same, others = ways.partition { |way| way.values.map { |name, value| Evaluator::Values.same?(@evaluator.evaluate(value, before: was, given:), after.fetch(name)) }.all? }
            return Differs.new("the state after isn't the spec's (line #{@definition.line})") if same.empty?

            Agrees.new(refused: nil, more: others.any?)
          end

          def word(code) = code ? "refuses with :#{code}" : "accepts"
          def true?(condition, was, given) = Evaluator::Values.truth(@evaluator.evaluate(condition, before: was, given:))

          # What the names of a called definition stand for, worked out where it is called.
          def names(given, outer, was, own)
            return own unless given

            around = names(outer&.given, outer&.outer, was, own)
            given.transform_values { |one| @evaluator.evaluate(one, before: was, given: around) }
          end

          # The id, or the input of this name.
          def asked(name, id, values) = plain(name) == @operation.id_name ? id : values.fetch(plain(name))

          # A state as the spec writes it.
          def record(state)
            kind = @operation.aggregate
            # escape: what a field holds, whatever the app's own reader says.
            fields = kind.fields.to_h { |field| [field.name.name, state.instance_variable_get(:"@#{field.name}")] }
            machine = kind.machine
            fields[machine.name.name] = state.instance_variable_get(:"@#{machine.name}").name if machine
            Evaluator::Values::Function.new(fields)
          end

          def notes
            said = @action.conditions.map(&:label)
            refused = @agrees.filter_map { |one| one.refused&.then { |at| said.fetch(at) } }
            notes = (said - refused).uniq.map { |label| "#{label} never refuses" }
            notes << "the spec also allows another state after this call" if @agrees.any?(&:more)
            notes
          end

          def no_answer
            line = @definition.line
            raise NoAnswer.new("#{@root.name}.tla:#{line}: #{@definition.name} can't be taken for some values, and no condition with a label says how they are refused.",
                               "give what is refused a condition with a label, such as full:: ….")
          end
        end
      end
    end
  end
end
