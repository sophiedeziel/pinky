# frozen_string_literal: true

require "pinky/internal/slice"
require_relative "calls"

module Pinky
  module Internal
    module TLA
      module Conformance
        # Each part of a flow, `Board_allowed` with `Board_after`, compared with its operation for every value. Other modules' operations are
        # here too, under the names that this spec has for them, so a copy can't drift (RFC 0016, "Flows").
        #
        #   Prover::Solver.open { |solver| TLA::Conformance::Parts.of(spec, modules, folder: "spec", solver:) } # Calls::Row, parts before flows
        class Parts
          FLOW = "Pinky can't compare a whole flow yet (#182): parts that are all done don't prove it, since what each one is given isn't compared"
          NAMED = /\A(.+)_(?:allowed|after)\z/
          private_constant :FLOW, :NAMED

          # Raises NoAnswer as Calls does, and for requirements that use another module's spec. Half of another module's flow is compared only with
          # `reader`, the Reader that read the spec: without one, it is refused.
          def self.of(spec, modules, folder:, solver:, tries: nil, reader: nil)
            connection = Connection.new(spec, modules, reader:)
            asked = connection.asked(folder)
            Contents.of(spec)
            new(spec, modules, asked, solver, tries, connection.halves).rows
          end

          def initialize(spec, modules, asked, solver, tries, halves = [])
            @halves = halves
            @tries = tries
            @spec = spec
            @root = spec.root
            @modules = modules
            @asked = asked
            @solver = solver
            @code = Code.new(spec, modules)
            @text = Contents::Text.new(spec)
          end

          def rows
            parts = @text.definitions.select { |one| @text.own?(@text.unit(one)) }.filter_map { |one| one.name[NAMED, 1] }.uniq.to_h { |name| [name, part(name)] }
            parts.values + @asked.filter_map { |branch| flow(branch, parts) } + @halves.map { |named| half(named, parts) }
          end

          private

          def find(name) = @text.find(@root, name)
          def plain(name) = name.sub(/__\d+\z/, "")

          def row(name, line, reason, status: :open) = Calls::Row.new(name:, status:, reasons: [reason], notes: [], line:, paths: 0)

          def part(name)
            allowed = find("#{name}_allowed")
            after = find("#{name}_after")
            line = (allowed || after)&.line || 1
            operation = @code.operations[name] or return row(name, line, "no operation #{name} in the app", status: :not_built)
            return row(name, line, "the spec has #{name}_after, and no #{name}_allowed says when it is refused") unless allowed
            return row(name, line, "the spec has no variable for #{operation.aggregate}, so nothing was compared") unless @code.held.include?(operation.aggregate)
            return row(name, line, "the code changes a record, and the spec has no #{name}_after") unless after || operation.verb == :reads

            compare(name, operation, allowed, after)
          end

          def compare(name, operation, allowed, after)
            link = links[operation]
            answers = (link&.answers || []).reject { |one| one == operation.id_name }.to_h { |one| [one, find("#{name}_#{one}")] }
            missing = answers.key(nil)
            return row(name, allowed.line, "a later part takes what it answers as #{missing}, and the spec has no #{name}_#{missing}") if missing

            stale = [allowed, after, *answers.values].compact.flat_map { |one| stale(one) }
            return row(name, allowed.line, stale.join("; ")) if stale.any?

            inputs = allowed.parameters.drop(1)
            others = [after, *answers.values].compact.filter_map { |one| (one.parameters.drop(1) - inputs).then { |more| "#{one.name} takes #{more.join(", ")}, and #{allowed.name} doesn't, so nothing was compared" if more.any? } }
            return row(name, allowed.line, others.join("; ")) if others.any?

            variable = @code.kinds.key(operation.aggregate).to_s
            said = answers.compact.transform_values { |one| call(one, variable) }
            found = Call.new(@spec, @code.kinds.compact, operation, action(allowed, after, variable), @solver, answered: link&.answered || [], answers: said, tries: @tries).result
            Calls::Row.of(name, allowed.line, found)
          end

          # Where a definition of a part, or one that it calls, reads a variable by its name. Here the part starts from the variable itself, so
          # nothing would differ. In a flow it can start from what an earlier part left, which only its first parameter has.
          def stale(definition)
            @text.reach([definition]).filter_map do |one|
              read = @text.nodes(one).find { |node| %i[variable primed].include?(node.form) } or next
              "#{definition.name} reads #{read.value}#{"'" if read.form == :primed} (#{@text.unit(one).name}.tla:#{read.line}), and a flow can start it from what an earlier part left: read #{definition.parameters.first || "a first parameter"} there"
            end
          end

          # The part as an action of its own: its conditions, what it stores, and nothing else changes. A read stores nothing.
          def action(allowed, after, variable)
            line = (after || allowed).line
            others = @text.modules.flat_map { |unit| unit.variables.keys }.uniq - (after ? [variable] : [])
            parts = [call(allowed, variable), *others.map { |name| made(:unchanged, nil, [made(:variable, name, [], line)], line) }]
            parts << made(:operator, "=", [made(:primed, variable, [], line), call(after, variable)], line) if after
            allowed.with(parameters: allowed.parameters.drop(1), body: made(:operator, "/\\", parts, line))
          end

          def call(definition, variable)
            line = definition.line
            made(:call, definition.name, [made(:variable, variable, [], line), *definition.parameters.drop(1).map { |name| made(:parameter, name, [], line) }], line)
          end

          def made(form, value, parts, line) = Spec::Expression.new(form:, value:, parts:, definitions: [], line:)

          # Which inputs and answers pass from one part to another, in any flow of the app.
          def links = @links ||= Slice.of(@code.held.fetch(0), @modules).links

          # It never reads better than its worst part, and it is never done.
          def flow(branch, parts)
            found = @code.own[branch.name] || @code.own[plain(branch.name)]
            return unless found && found < Pinky::Flow

            action = find(branch.name) or raise ArgumentError, "no definition of #{branch.name}"
            used = @text.nodes(action).select { |one| one.form == :call }.filter_map { |one| parts[one.value.to_s[NAMED, 1]] }.uniq
            status = used.any? { |one| one.status == :not_built } ? :not_built : :open
            Calls::Row.new(name: branch.name, status:, reasons: [FLOW, *used.map { |one| "its part #{one.name} is #{one.status.to_s.tr("_", " ")}" }], notes: [], line: action.line, paths: 0)
          end

          # Another module's flow, of which the spec writes the parts that it has the records of. What the others answer or refuse is left open,
          # so it is never done either.
          def half(named, parts)
            name = "#{named.home}_#{named.name}"
            found = @modules.flat_map { |mod| Connection.classes(mod) }.find { |one| one < Pinky::Flow && @code.called(one) == name } or raise ArgumentError, "no flow #{named}"
            action = find(name) or raise ArgumentError, "no definition of #{name}"
            here, away = found.parts.map(&:operation).partition { |one| @code.held.include?(one.aggregate) }
            used = here.filter_map { |one| parts[@code.called(one)] }.uniq
            left = "only half of it is here: what #{[away[0...-1].map(&:name).join(", "), away.last&.name].reject(&:empty?).join(" and ")} #{away.one? ? "answers or refuses" : "answer or refuse"} is left open, so a part here can look broken where the whole flow would refuse first" if away.any?
            status = used.any? { |one| one.status == :not_built } ? :not_built : :open
            Calls::Row.new(name:, status:, reasons: [FLOW, *left, *used.map { |one| "its part #{one.name} is #{one.status.to_s.tr("_", " ")}" }], notes: [], line: action.line, paths: 0)
          end
        end
      end
    end
  end
end
