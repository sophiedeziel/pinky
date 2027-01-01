# frozen_string_literal: true

require "pinky/internal/slice"
require_relative "calls"
require_relative "arguments"
require_relative "whole"

module Pinky
  module Internal
    module TLA
      module Conformance
        # Each part of a flow, `Board_allowed` with `Board_after`, compared with its operation for every value. Other modules' operations are
        # here too, under the names that this spec has for them, so a copy can't drift (RFC 0016, "Flows").
        #
        #   Prover::Solver.open { |solver| TLA::Conformance::Parts.of(spec, modules, folder: "spec", solver:) } # Calls::Row, parts before flows
        class Parts
          NAMED = /\A(.+)_(?:allowed|after)\z/
          private_constant :NAMED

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

          def flow(branch, parts)
            found = @code.own[branch.name] || @code.own[plain(branch.name)]
            return unless found && found < Pinky::Flow

            # A part of a flow of this module can write a record that the spec has no variable for: the export leaves it out (#459).
            away = away(found)
            left = "#{said(away)} #{away.one? ? "writes a record" : "write records"} that this spec has no variable for, so it stays open: what #{away.one? ? "it writes, answers or refuses" : "they write, answer or refuse"} isn't compared" if away.any?
            whole(branch.name, found, parts, left)
          end

          # The parts of a flow whose records the spec doesn't have.
          def away(flow) = flow.parts.map(&:operation).reject { |one| @code.held.include?(one.aggregate) }
          def said(operations) = [operations.take(operations.size - 1).map(&:name).join(", "), operations.last&.name.to_s].reject(&:empty?).join(" and ")

          # Another module's flow, of which the spec writes the parts that it has the records of. What the others answer or refuse is left open,
          # so it is never done either.
          def half(named, parts)
            name = "#{named.home}_#{named.name}"
            found = @modules.flat_map { |mod| Connection.classes(mod) }.find { |one| one < Pinky::Flow && @code.called(one) == name } or raise ArgumentError, "no flow #{named}"
            away = away(found)
            left = "only half of it is here, so it stays open, also when each part here is done: what #{said(away)} #{away.one? ? "answers or refuses" : "answer or refuse"} is left open, and a part here can look broken where the whole flow would refuse first" if away.any?
            whole(name, found, parts, left)
          end

          # A flow reads searched at best, as RFC 0016 says, and never better than its worst part. Each part has to get what the code gives it.
          def whole(name, flow, parts, left = nil)
            action = find(name) or raise ArgumentError, "no definition of #{name}"
            sliced = Slice.of(@code.written(flow).fetch(0), @modules).flows.find { |one| one.flow == flow } or raise ArgumentError, "no slice has #{flow}"
            given = Arguments.new(@text, @root, @code).differences(action, sliced)
            names = sliced.parts.map(&:operation).select { |one| @code.held.include?(one.aggregate) }.map { |one| @code.called(one) }.uniq
            elsewhere, absent = names.reject { |one| parts.key?(one) }.partition { |one| @code.in_spec(one) != one }
            missing = absent.map { |one| "its part #{one} has no #{one}_allowed in the spec, so nothing was compared" } +
                      elsewhere.map { |one| "its part #{@code.in_spec(one)} is another spec's, which compares it" }
            used = names.filter_map { |one| parts[one] }
            levels = used.map { |one| "its part #{one.name} is #{one.status.to_s.tr("_", " ")}" }
            status = if used.any? { |one| one.status == :not_built } then :not_built
                     elsif given.any? || missing.any? || left || used.any? { |one| !%i[done searched].include?(one.status) } then :open
                     else :searched
                     end
            same = "each part#{" here" if left} gets what the code gives it" if given.empty?
            return Calls::Row.new(name:, status:, reasons: [*given, same, left, *missing, *levels].compact, notes: [], line: action.line, paths: 0) unless status == :searched

            rules = flow.postconditions.size
            searched = rules.zero? ? "a flow reads searched, as RFC 0016 says, also when each part is done" : "its #{rules == 1 ? "rule" : "#{rules} rules"} in Ruby (ensures) #{rules == 1 ? "is" : "are"} only checked by the app's own search"
            notes = [same, *levels, searched].compact
            row = Calls::Row.new(name:, status:, reasons: [], notes:, line: action.line, paths: 0)
            return row unless (tries = @tries) && used.any? { |one| one.status == :searched }

            played(row, flow, action, tries, [same, *levels].compact)
          end

          # Where a part isn't proved, the whole flow is played too, by real calls from the states of the module, and compared with its action.
          def played(row, flow, action, tries, said)
            found = Whole.new(@spec, @code.kinds, flow, action, tries, starts: @code.starts).result
            return row.with(status: :open, reasons: [*found.reasons, *said], notes: [], run: found.run, searched: found.searched) unless found.status == :searched

            row.with(notes: [*row.notes, "a part isn't proved, so the whole flow was compared by real calls: #{found.searched&.words}"], searched: found.searched)
          end
        end
      end
    end
  end
end
