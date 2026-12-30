# frozen_string_literal: true

require_relative "code"
require_relative "tally"
require_relative "watching"
require_relative "rule_form"

module Pinky
  module Internal
    module TLA
      module Conformance
        # Each rule of a spec and of its requirements about a state, held against every record that the module's own rules allow (RFC 0016,
        # "Conformance"). RuleForm says which forms are compared. Every other one has a row that says why it isn't.
        #
        #   Prover::Solver.open { |solver| TLA::Conformance::Rules.of(spec, modules, folder: "spec", solver:) } # a Row for each
        class Rules
          # `status` is :done, for every record; :open; :not_built, for what the code doesn't have; or :design_only, for what only TLC checks.
          #
          # What a level needs (#183): `rests_on` are the module's rules that were taken as true of each record, so a rule that is done holds no
          # better than the lowest of them. `checks_nothing` is nil only when something shows that the rule checks something. Otherwise the rule is never
          # proved (#172): :never_false when no record at all breaks it, :premise_never_true when the A of an A => B never holds, and
          # :untold when Pinky can't tell.
          Row = Data.define(:name, :unit, :status, :reasons, :notes, :checks_nothing, :rests_on, :line, :paths)

          NOTES = {
            never_false: "no record at all breaks it, so it checks nothing",
            premise_never_true: "what it says before a => is never true of a record that the module's rules allow, so it checks nothing there",
            untold: "Pinky can't tell whether it checks anything"
          }.freeze
          private_constant :NOTES

          # Raises NoAnswer for a spec that connects in another way than Pinky works out.
          def self.of(spec, modules, folder:, solver:)
            Connection.new(spec, modules).asked(folder)
            new(spec, modules, solver).rows
          end

          def initialize(spec, modules, solver)
            @spec = spec
            @root = spec.root
            @contents = Contents.of(spec)
            @text = Contents::Text.new(spec)
            @code = Code.new(spec, modules)
            @solver = solver
            @assumed = {}
            @form = RuleForm.new(@text, @code.kinds.transform_values { |kind| kind && [*kind.fields.map(&:name), *kind.machine&.name].map(&:to_s) })
          end

          def rows
            @contents.items.filter_map do |item|
              next unless item.uses.intersect?(%i[rule step_rule run_rule])

              definition = @text.definitions.find { |one| one.name == item.name && @text.unit(one).name == item.unit } || raise(ArgumentError, "no definition of #{item.name}")
              rule(item, definition) unless records?(definition)
            end
          end

          private

          def row(item, status, reasons, notes: [], checks_nothing: :untold, rests_on: [], paths: 0)
            Row.new(name: item.name, unit: item.unit, status:, reasons:, notes:, checks_nothing:, rests_on:, line: item.line, paths:)
          end

          def rule(item, definition)
            left = item.marks.select { |mark| mark.word == "NotFollowed" }
            return row(item, :open, left.map { |mark| "a person still has to write #{mark}" }) if left.any?
            return row(item, :design_only, item.marks.map(&:to_s)) if item.marks.any?
            return row(item, :design_only, ["only TLC checks it, since it is about a whole run"]) if item.uses.include?(:run_rule)
            return row(item, :open, ["Pinky can't compare a rule about a step with the code yet"]) if item.uses.include?(:step_rule)

            given = other_requirements unless @text.own?(@text.unit(definition), except: requirements)
            return row(item, :open, [given]) if given

            compare(item, @form.read(definition))
          rescue RuleForm::Unlisted => e
            row(item, e.status, ["#{e.message} (#{e.unit}.tla:#{e.line})"])
          end

          def requirements = "#{@root.name}Requirements"

          # Why a name of the requirements may mean something else than in the spec, or nil. Connection has refused an INSTANCE that gives a
          # variable or a constant anything but itself.
          def other_requirements
            users = @text.modules.flat_map { |unit| unit.instances.filter_map { |one| unit.name if one.of == requirements } }
            "#{requirements} is used #{users.size} times, in #{users.uniq.join(" and ")}: write one INSTANCE #{requirements}, in #{@root.name}.tla" if users != [@root.name]
          end

          # \A id \in DOMAIN sailing : sailing[id] \in Sailing, for each aggregate: Declared compares these sets with the fields.
          def records?(definition)
            return false unless @text.unit(definition).equal?(@root)

            parts = definition.body.then { |body| body.form == :operator && body.value == "/\\" ? body.parts : [body] }
            parts.all? do |part|
              set, body = part.parts
              next false unless part.form == :all && set && body && set.value == "DOMAIN" && body.value == "\\in"

              variable = set.parts.fetch(0)
              record, of = body.parts
              kind = @code.kinds[variable.value.to_s]
              variable.form == :variable && kind && record && record.form == :apply && of && of.form == :call && of.value == @code.called(kind) &&
                record.parts.map { |one| [one.form, one.value] } == [[:variable, variable.value], [:parameter, part.value]]
            end
          end

          def compare(item, rules)
            @reasons = []
            @paths = 0
            @rests_on = []
            empty = rules.map { |one| each(one) }
            reasons = @reasons.uniq
            return row(item, :open, reasons, rests_on: @rests_on.uniq, paths: @paths) if reasons.any?

            nothing = NOTES.keys.find { |why| empty.include?(why) }
            row(item, :done, [], notes: nothing ? [NOTES.fetch(nothing)] : [], checks_nothing: nothing, rests_on: @rests_on.uniq, paths: @paths)
          end

          # Why one \A of a rule checks nothing, or nil. What breaks it goes to the reasons.
          def each(one)
            kind = @code.kinds[one.variable] || raise(ArgumentError, "no aggregate for #{one.variable}")
            evaluator = Watching.new(@spec.with(name: one.unit.name))
            tally = Tally.new(@solver, Tally.premises(@text, one.body, one.unit))
            statuses = kind.machine&.statuses || [nil]
            statuses.each do |status|
              assumed = assumed(kind, status)
              @rests_on.concat(assumed.rules)
              state = Proof::Unknowns.new("state", kind.fields)
              follow(evaluator, one, kind, status, state, assumed).each do |path|
                outcome = path.outcome
                next tally.stop(path, outcome) unless outcome.is_a?(Prover::Returned)

                said = Tally.held(outcome) or next
                tally.add(path, [state], said.fetch(0), said.fetch(1), said.fetch(2)) do |model|
                  ["the module's rules allow a #{Export::Names.short(kind)} that breaks it, #{shown(model, status)}. No run is known to reach it", *Said.left_out(assumed)]
                end
              end
            end
            @reasons.concat(tally.reasons)
            @reasons << "the module's rules allow no #{Export::Names.short(kind)}, so nothing was compared" if !tally.seen? && tally.reasons.empty?
            return if @reasons.any?

            # Neither the module's rules nor its limits are asked here.
            free = Proof::Limited.new("state", kind.fields)
            tally.checks_nothing(statuses.lazy.map { |status| [follow(evaluator, one, kind, status, free, Proof::Assumed::NOTHING), free.limits(declared: false), [free]] })
          end

          # What the module's rules say of a record, worked out once for all the rules of the spec.
          def assumed(kind, status) = @assumed[[kind, status]] ||= Proof::Assumed.of(kind, status, @solver)

          def follow(evaluator, one, kind, status, state, assumed)
            paths = evaluator.paths(*state.names) do |*integers|
              evaluator.watch do
                fields = state.symbolic(integers) or next
                Proof::Ending.watched do
                  Current.judging do
                    record = Proof.state(kind, fields, status)
                    next unless assumed.allow?(record)

                    id = Internal.id(kind, "own")
                    store = Evaluator::Store.new({ id => Said.record(record) })
                    holds = Evaluator::Values.truth(evaluator.evaluate(one.body, before: { one.variable => store }, given: { one.id => id }))
                    [holds, evaluator.asked.uniq, evaluator.met.uniq]
                  end
                end
              end
            end
            @paths += paths.size
            paths
          end

          def shown(model, status) = [Said.values(model).sub("any call", "any record"), *("in the status #{status}" if status)].join(", ")
        end
      end
    end
  end
end
