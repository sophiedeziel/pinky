# frozen_string_literal: true

require_relative "code"
require_relative "steps"
require_relative "rule_form"

module Pinky
  module Internal
    module TLA
      module Conformance
        # Each rule of a spec and of its requirements about a state, held against every record that the module's own rules allow (RFC 0016,
        # "Conformance"). And each rule about a step, held against every accepted call that changes a record, and against the records that a step
        # leaves as they are. RuleForm says which forms are compared. Every other one has a row that says why it isn't. Promises has the rows.
        class Rules
          # `status` is :done, for every record; :open; :not_built, for what the code doesn't have; or :design_only, for what only TLC checks.
          #
          # What a level needs (#183): `rests_on` are the module's rules that were taken as true of each record, so a rule that is done holds no
          # better than the lowest of them. `checks_nothing` is nil only when something shows that the rule checks something. Otherwise the rule is never
          # proved (#172): :never_false when no record at all breaks it, :premise_never_true when the A of an A => B never holds, and
          # :untold when Pinky can't tell.
          #
          # It is :searched, and never :done, when the prover can't follow it and real calls show nothing that breaks it: `searched` then says how
          # many (Tries::Bound). When they show something, it is :open, and `run` leads to the first one. It is :not_checked when it would need
          # real calls, and no search reached a state.
          Row = Data.define(:name, :unit, :status, :reasons, :notes, :checks_nothing, :rests_on, :line, :paths, :searched, :run) do
            # @implements Row

            def initialize(name:, unit:, status:, reasons:, notes:, checks_nothing:, rests_on:, line:, paths:, searched: nil, run: nil) = super

            # What real calls showed. `checks_nothing` is asked only when nothing broke it. Without a search, the row is :not_checked, with the
            # prover's reasons (RFC 0029).
            def self.searched(row, found)
              searched = found.searched or return row.with(status: :not_checked, reasons: [*row.reasons, Tries::NOT_SEARCHED])
              return row.with(status: :open, reasons: found.reasons, searched:, run: found.run) if found.reasons.any?
              return row.with(status: :open, reasons: ["none of the calls tried got through, so nothing was compared"], searched:) if searched.compared.zero?

              notes, checks_nothing = yield
              row.with(status: :searched, reasons: [], notes:, checks_nothing:, searched:)
            end
          end

          NOTES = {
            never_false: "no record at all breaks it, so it checks nothing",
            premise_never_true: "what it says before a => is never true of a record that the module's rules allow, so it checks nothing there",
            untold: "Pinky can't tell whether it checks anything"
          }.freeze
          STEP_NOTES = {
            never_false: "no two records at all break it, so it checks nothing",
            premise_never_true: "what it says before a => is never true of a step, so it checks nothing there",
            untold: NOTES.fetch(:untold)
          }.freeze
          private_constant :NOTES, :STEP_NOTES
          # Why a rule about a run is design only. Once pnk spec passes, the progress report names the fairness it holds under instead.
          ABOUT_A_RUN = "only TLC checks it, since it is about a whole run"

          # With `across` (Across), a rule about several aggregates is compared one step at a time by real calls. Without it, it is open.
          def initialize(spec, modules, solver, steps, across: nil)
            @across = across
            @spec = spec
            @root = spec.root
            @contents = Contents.of(spec)
            @text = Contents::Text.new(spec)
            @code = Code.new(spec, modules)
            @solver = solver
            @steps = steps
            @form = RuleForm.new(@text, @code.kinds.transform_values { |kind| kind && [*kind.fields.map(&:name), *kind.machine&.name].map(&:to_s) })
          end

          # A Row for each, or what gives it once the operations have been followed.
          def asked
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
            return row(item, :design_only, [ABOUT_A_RUN]) if item.uses.include?(:run_rule)

            given = other_requirements unless @text.own?(@text.unit(definition), except: requirements)
            return row(item, :open, [given]) if given

            item.uses.include?(:step_rule) ? ask(item, @form.read_steps(definition), definition) : compare(item, @form.read(definition))
          rescue RuleForm::Unlisted => e
            several(item, definition, e) || row(item, e.status, ["#{e.message} (#{e.unit}.tla:#{e.line})"])
          end

          # A rule that isn't about each record by itself, and reads more than one variable: with real calls, it is compared one step at a
          # time (#182). Nil otherwise.
          def several(item, definition, error)
            across = @across or return
            return if error.status == :not_built || Across.read(@text, definition).size < 2

            item.uses.include?(:step_rule) ? across.step(item, definition) : across.state(item, definition)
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

          # A record is changed by one operation at a time, except in a flow that changes it in two parts. A creation has nothing to keep: its record
          # isn't in DOMAIN before.
          def ask(item, rules, definition)
            # escape: Steep reads a pair as a list.
            checks = [] #: Array[[kind, Steps::Check]]
            rules.each do |one|
              holds = lambda do |evaluator, step|
                evaluator.evaluate(one.body, unit: one.unit.name, before: { one.variable => step.before }, after: { one.variable => step.after }, given: { one.id => step.id })
              end
              kind = @code.kinds[one.variable] || raise(ArgumentError, "no aggregate for #{one.variable}")
              check = Steps::Check.new(tally: Tally.new(@solver, Tally.premises(@text, one.body, one.unit)), holds:)
              @code.changing(kind).each { |operation| @steps.ask(operation, check) }
              checks << [kind, check]
            end
            # A flow that changes a record in two parts is one step too: with real calls, the whole rule is asked of each step.
            across = @across
            whole = across.step(item, definition) if across && checks.any? { |kind, _| @code.twice(kind).any? }
            -> { found(item, checks, whole) }
          end

          def found(item, checks, whole = nil)
            paths = 0
            reasons = checks.flat_map do |kind, check|
              name = Export::Names.short(kind)
              operations = @code.changing(kind)
              # Before the records that are left alone, which would hide it.
              idle = "no accepted call changes a #{name}, so nothing was compared" unless check.tally.seen? || check.tally.reasons.any?
              paths += operations.sum { |one| @steps.paths(one) } + @steps.leave(kind, check)
              [idle, *check.tally.reasons].compact
            end.uniq
            # With such a flow, each step is compared by real calls, when they are given, unless the prover found what breaks it.
            return whole.call if whole && checks.all? { |_, check| check.tally.reasons.empty? || check.tally.untold? }

            reasons |= whole ? [] : checks.flat_map { |kind, _| @code.twice(kind).map { |flow| "#{flow} changes a #{Export::Names.short(kind)} in two parts, and two right steps can break it together. Pinky compares that by real calls only, and none were given" } }
            rests_on = checks.flat_map { |kind, _| @steps.rests_on(kind) }.uniq
            if reasons.empty?
              notes, nothing = checks_nothing(checks)
              return row(item, :done, [], notes:, checks_nothing: nothing, rests_on:, paths:)
            end

            open = row(item, :open, reasons, rests_on:, paths:)
            found = search(checks) or return open
            Row.searched(open, found) { checks_nothing(checks) }
          end

          # The notes and why it checks nothing, or nil.
          def checks_nothing(checks)
            empty = checks.map { |kind, check| @steps.checks_nothing(kind, check) }
            nothing = STEP_NOTES.keys.find { |why| empty.include?(why) }
            [nothing ? [STEP_NOTES.fetch(nothing)] : [], nothing]
          end

          # Real calls, when each check that is open is so only because nobody can tell, and no flow changes the record in two parts. Nil otherwise.
          def search(checks)
            return unless checks.all? { |kind, check| @code.twice(kind).empty? && ((check.tally.reasons.empty? && check.tally.seen?) || check.tally.untold?) }

            found = checks.reject { |_, check| check.tally.reasons.empty? }.map { |kind, check| @steps.search(kind, @code.changing(kind), check, leave: true) || return }
            found.reduce(:+)
          end

          # Why one \A of a rule checks nothing, or nil. What breaks it goes to the reasons.
          def each(one)
            kind = @code.kinds[one.variable] || raise(ArgumentError, "no aggregate for #{one.variable}")
            evaluator = Watching.new(@spec.with(name: one.unit.name))
            tally = Tally.new(@solver, Tally.premises(@text, one.body, one.unit))
            statuses = kind.machine&.statuses || [nil]
            statuses.each do |status|
              assumed = @steps.assumed(kind, status)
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
