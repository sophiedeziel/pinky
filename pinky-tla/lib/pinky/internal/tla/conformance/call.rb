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
        #   call = TLA::Conformance::Call.new(spec, { "sailing" => Crossings::Sailing }, Crossings::Board, action, solver)
        #   call.result # done and proved, or open with what differs
        #
        # Raises NoAnswer for an action that can't be taken where no condition with a label is false: it doesn't say how to refuse.
        class Call
          # `status` is :done, for every value, or :open. `reasons` has what differs or what nobody could follow, and `notes` what is worth
          # knowing of a call that is done: a condition that never refuses, and another state that the spec allows.
          Result = Data.define(:status, :reasons, :notes, :paths)

          # A transaction with one record, or none. It keeps what is written.
          class Kept
            # The events that lead to a state: none has to be known.
            Stream = Data.define(:state) { def reduce(_) = state }

            attr_reader :written

            def initialize(state, made, fresh)
              @state = state
              @made = made
              @fresh = fresh
              @written = []
            end

            def load(_id) = @state && Stream.new(@state)
            def made?(_id) = @made
            def append(id, events) = @written << [id, events]
            def create(_kind, events) = @fresh.tap { |id| append(id, events) }
          end

          # `kinds` has the aggregate of each variable of the spec.
          def initialize(spec, kinds, operation, action, solver)
            @root = spec.root
            @kinds = kinds
            @operation = operation
            @action = action
            @solver = solver
            @variable = kinds.key(operation.aggregate) || raise(ArgumentError, "no variable for #{operation.aggregate}")
            @own, @elsewhere = %w[own elsewhere].map { |key| Internal.id(operation.aggregate, key) }
            @other = Internal.id(Aggregate, "other")
            @evaluator = Evaluator::Followed.new(spec, constants: ids)
            same_inputs
          end

          def result
            @found = Hash.new { |all, kind| all[kind] = [] }
            @paths = 0
            places.each { |id, status| follow(id, status) }
            reasons = [*@found[:different], *@found[:open]].uniq
            reasons << "no call got through, so nothing was compared" if reasons.empty? && !@found[:agrees].include?(:accepted)
            Result.new(status: reasons.empty? ? :done : :open, reasons:, notes: reasons.empty? ? notes : [], paths: @paths)
          end

          private

          def creates? = @operation.verb == :creates

          # Asked before anything runs: Declared has the row for an input that only one of them has.
          def same_inputs
            theirs = @action.definition.parameters.map { |name| plain(name) }
            ours = [@operation.id_name, *@operation.input.fields.map(&:name)]
            return if theirs.sort == ours.sort

            raise NoAnswer.new("#{@root.name}.tla:#{@action.definition.line}: #{@action.definition.name} takes #{theirs.join(", ")}, and #{@operation} takes #{ours.join(", ")}.", "give both the same inputs.")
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
            state = Proof::Unknowns.new("state", id == @own && !creates? ? @operation.aggregate.fields : [])
            # Any value that can be asked, also one that is refused.
            input = Proof::Unknowns.new("input", @operation.input.fields.map { |field| field.with(min: nil, max: nil) })
            assumed = id == @own && !creates? ? Proof::Assumed.of(@operation.aggregate, status, @solver) : Proof::Assumed::NOTHING
            paths = @evaluator.paths(*state.names, *input.names) do |*integers|
              Proof::Ending.watched { Current.judging { compare(id, status, state, input, assumed, integers) } }
            end
            @paths += paths.size
            paths.each { |path| settle(path) }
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
            return if outcome.is_a?(Prover::Returned) && outcome.value.nil?

            answer = @solver.ask(path.conditions, path.unknowns)
            return if answer.is_a?(Prover::Unsatisfiable)
            return @found[:open] << answer.message if answer.is_a?(Prover::Unsettled)
            return @found[:open] << said(outcome) unless outcome.is_a?(Prover::Returned)

            kind, *what = outcome.value
            no_answer if kind == :unsaid
            @found[kind].concat(kind == :different ? ["#{what.fetch(0)}, #{shown(answer.model)}"] : what)
          end

          def shown(model)
            known = model.reject { |name, _| name.end_with?(", its characters") }
            known.empty? ? "for any call" : "for example with #{known.map { |name, value| "#{name} #{value}" }.join(", ")}"
          end

          def said(outcome)
            return "Pinky can't follow it: #{outcome.reason}, at #{outcome.location}" if outcome.is_a?(Prover::NoTranslation)

            error = outcome.error
            return "the spec has no value there: #{error.message}, at #{error.unit}.tla:#{error.line}" if error.is_a?(Evaluator::Unevaluated)

            "the code raises #{error.class}: #{error.message.lines.first.to_s.strip}"
          end

          def judge(id, before, values)
            attempt = Attempt.new(@operation)
            kept = Kept.new(before, id == @own, @own)
            fits = attempt.fits?(creates? ? values : { @operation.id_name => id, **values })
            done = attempt.run(kept, (id unless creates?), @operation.input.new(**values)) if fits
            code = fits ? (done.code if done.is_a?(Refusal)) : :invalid_input
            return [:different, "the code refuses with :#{code}, and has written something"] if code && kept.written.any?
            # An id of another kind is no value of the spec's, so the spec isn't asked (RFC 0016, "The numbers allowed, compared and tried").
            return code == :invalid_input ? [:agrees, :another_kind] : [:different, "the code takes an id of another kind"] if id == @other

            stored = { @variable => { id => record(done.after) } } if done.is_a?(Attempt::Done)
            against(id, before, values, code, stored)
          end

          # What the spec says of the same call.
          def against(id, before, values, code, stored)
            was = @kinds.keys.to_h { |name| [name, Evaluator::Store.new({})] }
            was[@variable] = before ? Evaluator::Store.new({ id => record(before) }) : Evaluator::Store.new({}, missing: [id])
            given = @action.definition.parameters.to_h { |name| [name, asked(name, id, values)] }
            refused = @action.conditions.index { |one| !true?(one.body, was, names(one.names, one.outer, was, given)) }
            label = @action.conditions.fetch(refused).label if refused
            return code&.name == label ? [:agrees, refused] : [:different, "the code #{word(code)}, and the spec #{word(label)}"] if refused

            ways = @action.ways.select { |way| way.conditions.all? { |one| true?(one, was, given) } }
            return [:unsaid] if ways.empty?
            return [:different, "the code #{word(code)}, and the spec allows it"] if code

            record = stored.fetch(@variable).fetch(id)
            after = was.merge(@variable => before ? was.fetch(@variable).put(id, record) : was.fetch(@variable).over(Evaluator::Values::Function.new({ id => record })))
            same, others = ways.partition { |way| way.values.map { |name, value| Evaluator::Values.same?(@evaluator.evaluate(value, before: was, given:), after.fetch(name)) }.all? }
            return [:different, "the state after isn't the spec's (line #{@action.definition.line})"] if same.empty?

            others.any? ? %i[agrees accepted more] : %i[agrees accepted]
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
            never = @action.conditions.each_index.reject { |at| @found[:agrees].include?(at) }.map { |at| @action.conditions.fetch(at).label }
            [*never.uniq.map { |label| "#{label} never refuses" }, *("the spec also allows another state after this call" if @found[:agrees].include?(:more))]
          end

          def no_answer
            line = @action.definition.line
            raise NoAnswer.new("#{@root.name}.tla:#{line}: #{@action.definition.name} can't be taken for some values, and no condition with a label says how they are refused.",
                               "give what is refused a condition with a label, such as full:: ….")
          end
        end
      end
    end
  end
end
