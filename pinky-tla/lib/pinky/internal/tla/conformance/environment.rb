# frozen_string_literal: true

require_relative "calls"
require_relative "code"
require_relative "said"
require_relative "tries"
require_relative "whole"

module Pinky
  module Internal
    module TLA
      module Conformance
        # What `Environment` says of the other modules of the app, compared with their code (RFC 0016, "Exporting a slice"). A call of
        # another module that the spec writes out, or half of a flow, has the row of a flow (Parts). These are the others:
        #
        # - `Neighbours_change` as the export writes it, by reading: no call of another module that writes its records changes anything
        #   else of the spec (Connection), and each record that they leave keeps the rules of its aggregate, at the level of that module's own
        #   check. Its …_rules are held against the records that the code's rules allow, from the states of the module. No call is played.
        # - A narrower one (Connection#narrower), by real calls of each of those, from the same states: each step that the code takes has to
        #   be one that it allows.
        # - The variables in `Outside`, which Pinky has no concept for: only TLC checks them.
        #
        #   TLA::Conformance::Environment.of(spec, modules, folder: "spec", tries:) # a Calls::Row for each
        class Environment
          NAME = "Neighbours_change"
          UNCONFIRMED = "It is unconfirmed: the code may be wrong there, or a requirement is missing that says no run gets there."
          private_constant :NAME, :UNCONFIRMED

          # Raises NoAnswer as Connection does. Without `tries` (Tries), nothing is held against the code's records, so the row is open.
          def self.of(spec, modules, folder:, tries: nil, reader: nil)
            connection = Connection.new(spec, modules, reader:)
            connection.asked(folder)
            new(spec, modules, connection.halves.map { |named| "#{named.home}_#{named.name}" }, connection.narrower, tries).rows
          end

          # The rows of rules that only TLC checks, where they read what a narrower Neighbours_change changes: TLC's answer rests on it, so
          # none of them is established by conformance (RFC 0016, "Exporting a slice"). Its own row says whether it was compared.
          def self.resting(spec, rows, narrower)
            text = Contents::Text.new(spec)
            changed = text.find(spec.root, NAME)&.then { |one| text.nodes(one).filter_map { |node| node.value.to_s if node.form == :primed } } || []
            return rows if narrower.empty? || changed.empty?

            rows.map do |row|
              definition = text.definitions.find { |one| one.name == row.name && text.unit(one).name == row.unit } if row.status == :design_only
              read = text.reach([definition].compact).flat_map { |one| text.nodes(one) }.filter_map { |node| node.value.to_s if node.form == :variable }
              next row unless read.intersect?(changed)

              row.with(reasons: [*row.reasons, "it isn't established: TLC checks it with #{NAME}, which is narrower than what the export writes, and only the row of #{NAME} says whether the other modules' code keeps to it"])
            end
          end

          # `halves` are the calls of other modules that the spec writes out by name, and `narrower` says where Neighbours_change is narrower
          # than what the export writes.
          def initialize(spec, modules, halves, narrower, tries)
            @modules = modules
            @halves = halves
            @narrower = narrower
            @tries = tries
            @code = Code.new(spec, modules)
            @opened = opened(spec)
            @text = Contents::Text.new(@opened)
            @root = @opened.root
            @evaluator = Evaluator.new(@opened, constants: constants)
          end

          def rows = [neighbours, outside].compact

          private

          def row(status, reasons, notes, line, run: nil) = Calls::Row.new(name: NAME, status:, reasons:, notes:, line:, paths: 0, run:)

          # NotFollowed("where", value) is its value: TLC reads it so, and a rule that nobody has written yet is TRUE.
          def opened(spec)
            spec.with(modules: spec.modules.transform_values { |unit| unit.with(definitions: unit.definitions.map { |one| one.with(body: open(one.body)) }) })
          end

          def open(expression)
            return open(expression.parts.fetch(1)) if %i[operator call].include?(expression.form) && expression.value == "NotFollowed" && expression.parts.size == 2

            expression.with(parts: expression.parts.map { |part| open(part) }, definitions: expression.definitions.map { |one| one.with(body: open(one.body)) })
          end

          def outside
            names = @code.outside
            return if names.empty?

            line = @text.find(@root, "Outside")&.line || 1
            reason = "#{names.join(", ")} #{names.one? ? "stands" : "stand"} for what is outside the app, and Pinky has no concept for it: only TLC checks what Environment says of #{names.one? ? "it" : "them"} (RFC 0016)"
            Calls::Row.new(name: "Outside", status: :design_only, reasons: [reason], notes: [], line:, paths: 0)
          end

          def neighbours
            definition = @text.find(@root, NAME) or return
            @body = body(definition.body)
            @bound = bound(definition.body)
            @effects = effects
            kinds = @effects.keys.filter_map { |variable| @code.kinds[variable] }
            records = kinds.map { |kind| Export::Names.short(kind) }.join(" and ")
            writers = writers(kinds)
            return row(:done, [], ["no call of another module writes a #{records}, so the code does nothing that it leaves out"], definition.line) if writers.empty?

            @starts = [*@code.held, *writers.flat_map { |one| one < Pinky::Flow ? one.parts.map { |part| part.operation.aggregate } : [one.aggregate] }].uniq
            named = writers.map { |one| Export::Names.short(one) }.then { |all| all.size > 1 ? "#{all.take(all.size - 1).join(", ")} and #{all.last}" : all.join }
            more = writers.filter_map { |one| (@code.written(one) & @code.held - kinds).then { |also| "#{Export::Names.short(one)} also changes #{also.map { |kind| Export::Names.short(kind) }.join(" and ")}, which Neighbours_change leaves as it is" if also.any? } }
            return row(:open, more, [], definition.line) if more.any?

            said = "the calls of other modules that write these records are #{named}"
            return narrower(definition, writers, said) if @narrower.any?

            tries = @tries or return row(:open, ["its …_rules are held against the records that the code's rules allow, from the states of the app's search, and none were given"], [], definition.line)
            differs, agrees = rules(tries, read: true)
            return row(:open, differs, [], definition.line) if differs.any?

            levels = kinds.flat_map(&:invariants).map { |rule| rule.sentence.inspect }
            notes = ["by reading: #{said}, and none of them changes anything else that the spec has. No call was played",
                     "each record that they leave keeps the rules of its aggregate, no better than the level that their own module's check gives them#{": #{levels.join(", ")}" if levels.any?}",
                     *agrees]
            row(:searched, [], notes, definition.line)
          end

          # The calls of other modules that anyone may make and that write these records, except those that the spec writes out.
          def writers(kinds)
            others = @modules.reject { |mod| Connection.written(mod) == @root.name }
            # escape: a module says what a name stands for in a private method, as its calls do.
            calls = others.flat_map { |mod| mod.exposes.map { |name| mod.__send__(:_operation, name) } }
            calls.select { |one| (one < Pinky::Operation || one < Pinky::Flow) && @code.written(one).intersect?(kinds) && !@halves.include?(@code.called(one)) }
          end

          # Each …_rules of Neighbours_change, held against every record of its aggregate in the states of the module, which keep the
          # code's rules: what differs, then how far each one that agrees was held. When it is only `read`, the sets of new records are
          # held against them too, since no real call does it.
          def rules(tries, read: false)
            all = tries.starts_of(@starts).flat_map { |start| start.system.to_a }.uniq
            said = @body.filter_map do |condition|
              inner = condition.form == :all ? condition.parts.fetch(1) : condition
              record = inner.parts.first if inner.form == :call && inner.value.to_s.end_with?("_rules") && inner.parts.size == 1
              new = record && (record.form == :apply ? record.parts.first : record)
              name = new.value.to_s if new && new.form == :parameter
              variable = @effects.find { |_, names| name && names.include?(name) }&.first or next
              kind = @code.kinds[variable] or next
              mine = all.select { |id, _| id.kind == kind }.map(&:last).uniq
              next [false, "no record of #{Export::Names.short(kind)} was reached or made from the code's rules, so #{inner.value} wasn't compared with them"] if mine.empty?

              broken = mine.find { |state| !truth(inner.with(parts: [made(:parameter, "record")]), { "record" => Said.record(state) }) }
              next [false, "#{inner.value} refuses a #{Export::Names.short(kind)} that the rules of #{kind} allow: #{described(broken)}"] if broken

              [true, "#{inner.value} allows #{mine.one? ? "the one record" : "each of the #{Levels.grouped(mine.size)} records"} of #{Export::Names.short(kind)} that the search reached or that were made from the code's rules"]
              # escape: Steep reads each pair as a list.
            end #: Array[[bool, String]]
            return [said.reject(&:first).map(&:last), said.select(&:first).map(&:last)] unless read

            differs, agrees = anys(all)
            [[*said.reject(&:first).map(&:last), *differs], [*said.select(&:first).map(&:last), *agrees]]
          rescue Evaluator::Unevaluated, Evaluator::Values::Unclear => e
            [[Said.outcome(Prover::Raised.new(e, nil))], []]
          end

          # Real calls of each writer from the states of the module: the state before and after each one that the code accepts.
          def narrower(definition, writers, said)
            narrower = narrowed
            tries = @tries or return row(:open, ["#{narrower}. Only real calls of the other modules can compare it, and none were given"], [], definition.line)

            differs, = rules(tries)
            # escape: an empty hash doesn't say what it will hold.
            broken = {} #: Hash[String, Tries::Played]
            accepted = 0
            bounds = Proof::Ending.refused do
              writers.map do |called|
                # A call counts as compared once the code accepts it.
                tries.each_call(called, @starts) do |played|
                  after = played(called, played) or next false
                  accepted += 1
                  what = allows(played.start.system, after) or next true
                  what = "#{Export::Names.short(called)} #{what}"
                  broken[what] = played if !broken.key?(what) || (played.run && !broken.fetch(what).run)
                  true
                end
              end
            end
            reasons = [*differs, *broken.map { |what, played| played.run ? what : "#{what}, from a state made from the rules that no known run reaches: #{Said.system(played.start.system)}, with #{Said.input(played.values, played.start.system)}. #{UNCONFIRMED}" }]
            return row(:open, reasons, [narrower], definition.line, run: broken.values.filter_map(&:run).first) if reasons.any?
            return row(:open, ["#{narrower}, and none of the calls of the other modules got through, so nothing was compared"], [], definition.line) if accepted.zero?

            tried = bounds.sum(&:tried)
            calls = bounds.sum(&:calls)
            row(:searched, [], [narrower, "#{said}: #{Levels.grouped(tried)} of #{Levels.grouped(calls)} of their calls tried, and each step that the code took is one that it allows"], definition.line)
          rescue Evaluator::Unevaluated, Evaluator::Values::Unclear => e
            row(:open, [Said.outcome(Prover::Raised.new(e, nil))], [narrowed], definition.line)
          rescue Evaluator::Unfollowed => e
            row(:open, ["Pinky can't work out what Neighbours_change says of a real step: it asks for #{e.message}"], [narrowed], definition.line)
          end

          def narrowed = "it is narrower than what the export writes: it #{@narrower.join("; it ")}"

          # What the body says once each \E is taken away, one condition at a time.
          def body(expression)
            expression = expression.parts.fetch(1) while expression.form == :exists
            expression.form == :operator && expression.value == "/\\" ? expression.parts : [expression]
          end

          # The sets that each name of an \E takes its value from.
          def bound(expression)
            # escape: an empty hash doesn't say what it will hold.
            found = {} #: Hash[String, Spec::Expression]
            while expression.form == :exists
              found[expression.value.to_s] = expression.parts.fetch(0)
              expression = expression.parts.fetch(1)
            end
            found
          end

          # For each variable that it changes, the names of what it is changed with: `x' = new @@ x`, with the ids that `new` is for, or
          # `x' = (id :> record) @@ x`. Connection has refused any other form.
          def effects
            @body.filter_map do |one|
              next unless one.form == :operator && one.value == "=" && one.parts.first&.form == :primed

              variable = one.parts.fetch(0).value.to_s
              new = one.parts.fetch(1).parts.fetch(0)
              next [variable, [nil, new.value.to_s]] if new.form == :parameter

              id, record = new.parts
              [variable, [id&.value.to_s, record&.value.to_s]]
            end.to_h
          end

          # Why the step from `before` to `after` is none that Neighbours_change allows, or nil when it is one.
          def allows(before, after)
            was = stores(before)
            now = stores(after)
            return if was.all? { |name, store| Evaluator::Values.same?(store, now.fetch(name)) }

            # escape: an empty hash doesn't say what it will hold.
            given = {} #: Hash[String, Evaluator::Values::value]
            @effects.each do |variable, (id, record)|
              old = records(before, variable)
              new = records(after, variable)
              gone = old.keys - new.keys
              return "removes a record of #{variable}, and Neighbours_change never does" if gone.any?

              changed = new.reject { |key, state| old[key] == state }
              if id
                return "changes #{changed.size} records of #{variable} at once, and Neighbours_change changes one at a time" if changed.size > 1

                key, state = changed.first || old.first || (return "changes no record of #{variable}, and Neighbours_change always changes one")
                given[id] = key
                given[record.to_s] = Said.record(state)
              else
                made = Evaluator::Values::Function.new(changed.transform_values { |state| Said.record(state) })
                set = @bound.fetch(record.to_s)
                ids = set.parts.fetch(0) if set.form == :functions
                given[ids.value.to_s] = Evaluator::Values::Group.of(changed.keys) if ids && ids.form == :parameter
                given[record.to_s] = made
              end
            end
            outside = @bound.filter_map { |name, set| member(set, given.fetch(name), records_of(name)) if given.key?(name) }.first
            return outside if outside

            broken = @body.find { |one| !effect?(one) && !truth(one, given, before: was, after: now) }
            return unless broken

            changed = was.keys.reject { |name| @effects.key?(name) || Evaluator::Values.same?(was.fetch(name), now.fetch(name)) }
            return "changes #{changed.join(" and ")}, which Neighbours_change leaves as it is" if broken.form == :unchanged && changed.any?

            "breaks what Neighbours_change says at line #{broken.line}"
          end

          # The variable whose new records a name of an \E stands for.
          def records_of(name) = @effects.find { |_, names| names.include?(name) }&.first.to_s

          def effect?(one) = one.form == :operator && one.value == "=" && one.parts.first&.form == :primed && @effects.key?(one.parts.fetch(0).value.to_s)

          # Why a value of an \E isn't in its set, or nil. Only a set that is written out is asked: one from a constant has the values that TLC
          # tries, and those never say what is allowed. Ids are of their kind, as the code makes them.
          def member(set, value, variable)
            records = set.form == :functions ? Evaluator::Values.function(value).values : [value]
            fields(set).each do |field, values|
              allowed = limit(values) or next
              return unseen(variable, field, values) if allowed == :unseen

              wrong = records.find { |one| !allowed.has?(Evaluator::Values.function(one).at(field)) }
              return "leaves a record of #{variable} whose #{field} is #{Evaluator::Values.function(wrong).at(field).inspect}, and Neighbours_change allows none such" if wrong
            end
            nil
          end

          # Each field of the record set that an \E takes a new record from, with its set, or none when it is no record set.
          def fields(set)
            set = set.parts.fetch(1) if set.form == :functions
            set = @text.find(@root, set.value.to_s)&.body || break while set.form == :call && set.parts.empty?
            names = set.value
            return {} unless set.form == :record_set && names.is_a?(Array)

            names.zip(set.parts).filter_map { |name, values| [name, values] if values }.to_h
          end

          # What a field's set allows: nil for a constant alone, which has the values that TLC tries and never says what is allowed; the set
          # for one written out, also beside a constant with \cap, as the export writes a limit; and :unseen for a constant in any other form,
          # since Pinky can't tell which values TLC tries there (the .cfg may change), so nothing that it allows or leaves out is known.
          def limit(values)
            return if values.form == :constant
            return Evaluator::Values.group(@evaluator.evaluate(values)) if written(values).none? { |one| one.form == :constant }

            bare = values.parts.reject { |one| one.form == :constant }
            alone = bare.first if values.form == :operator && values.value == "\\cap" && values.parts.size == 2 && bare.size == 1
            return :unseen unless alone && written(alone).none? { |one| one.form == :constant }

            Evaluator::Values.group(@evaluator.evaluate(alone))
          end

          def unseen(variable, field, values)
            constants = written(values).select { |one| one.form == :constant }.map(&:value).uniq
            "not compared: #{variable}'s #{field}, since its set uses #{constants.join(" and ")} beside other values, and Pinky can't tell which of them the code gives"
          end

          # Each set of new records, held against every record of its aggregate in the states of the module: what differs, then how far each
          # one that agrees was held. Only a field written out, or a limit beside a constant, says anything.
          def anys(all)
            said = @bound.filter_map do |name, set|
              variable = records_of(name)
              kind = @code.kinds[variable] or next
              said = fields(set)
              next if said.empty? || said.values.all? { |values| values.form == :constant }

              named = set.form == :functions ? set.parts.fetch(1) : set
              mine = all.select { |id, _| id.kind == kind }.map(&:last).uniq
              next [false, "no record of #{Export::Names.short(kind)} was reached or made from the code's rules, so #{named.value} wasn't compared with them"] if mine.empty?

              wrong = mine.lazy.filter_map { |state| member(set, set.form == :functions ? Evaluator::Values::Function.new({ 0 => Said.record(state) }) : Said.record(state), variable) }.first
              next [false, wrong.start_with?("not compared") ? wrong : "#{named.value} #{wrong.sub(/\Aleaves a record/, "leaves out a record")}"] if wrong

              [true, "#{named.value} allows #{mine.one? ? "the one record" : "each of the #{Levels.grouped(mine.size)} records"} of #{Export::Names.short(kind)} that the search reached or that were made from the code's rules"]
              # escape: as for rules.
            end #: Array[[bool, String]]
            [said.reject(&:first).map(&:last), said.select(&:first).map(&:last)]
          end

          def written(expression) = [expression, *expression.parts.flat_map { |part| written(part) }]

          def truth(expression, given, before: {}, after: {}) = Evaluator::Values.truth(@evaluator.evaluate(expression, before:, after:, given:))

          # Every variable of the spec, with every record of its aggregate: a start is the whole store.
          def stores(system)
            @root.variables.keys.to_h { |name| [name, Evaluator::Values::Function.new(records(system, name).transform_values { |state| Said.record(state) })] }
          end

          def records(system, variable)
            kind = @code.kinds[variable]
            kind ? system.select { |id, _| id.kind == kind } : {}
          end

          # What the code does from a start: the records after, or nil when it refuses or raises. A call that raises keeps nothing.
          def played(called, played)
            system = played.start.system
            kept = Whole::Kept.new(system, fresh(called, system).values)
            done = Current.judging { called < Pinky::Flow ? flow(called, kept, played.values) : operation(called, kept, played.values) }
            kept.states if done
          rescue Violation, Run::Failure
            nil
          end

          def flow(called, kept, values)
            # escape: a writer is an operation or a flow, which share no type.
            flow = called #: singleton(Pinky::Flow)
            input = flow.plan.input.judge(values)
            !input.is_a?(Refusal) && FlowRun.new(flow).play(kept, input).is_a?(FlowRun::Accepted)
          end

          def operation(called, kept, values)
            attempt = Attempt.new(called)
            judged = attempt.judge(values)
            return false if judged.is_a?(Refusal)

            id, input = judged
            !attempt.run(kept, id, input).is_a?(Refusal)
          end

          # The id that each part that creates makes, as a store would count them.
          def fresh(called, system)
            operations = called < Pinky::Flow ? called.parts.map { |part| [part.id_name, part.operation] } : [[called.id_name, called]]
            operations.select { |_, one| one.verb == :creates }.each_with_index.to_h { |(name, one), at| [name, Run.made(one.aggregate, system.size + at + 1)] }
          end

          # The sets of ids of each aggregate, and the ids of every other kind.
          def constants
            kinds = @code.kinds.values.compact.uniq
            others = Evaluator::Values::Group.new(-> { raise Evaluator::Unfollowed, "every id" }) { |id| id.is_a?(Id) && !kinds.include?(id.kind) }
            { **Whole.constants(@root, @code.kinds), Connection::Links::OTHERS => others }
          end

          def described(state) = state ? Said.record(state).pairs.map { |name, value| "#{name} #{value.inspect}" }.join(", ") : "no record"
          def made(form, value) = Spec::Expression.new(form:, value:, parts: [], definitions: [], line: 0)
        end
      end
    end
  end
end
