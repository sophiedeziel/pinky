# frozen_string_literal: true

require_relative "connection/links"
require_relative "connection/expansion"
require_relative "connection/shapes"
require_relative "connection/keeping"
require_relative "connection/calls"

module Pinky
  module Internal
    module TLA
      # How a spec connects to those that it uses, worked out and compared with what is written (RFC 0016, "Flows"): one variable
      # for each aggregate, and each call that changes its records once, whole, with its own ids. TLC can't see a mistake here: it
      # checks what is written, and a call that was forgotten breaks no rule.
      #
      #   TLA::Connection.new(TLA::Reader.new(java).read("spec/Sales.tla"), modules).check("spec")
      #
      # What it can't work out is refused too. So is a spec that has its own copy of another module whose spec is there (RFC 0036).
      class Connection
        # How many problems one message names.
        MOST = 10
        private_constant :MOST

        # `modules` are those of the app's code: any of them may have a call that changes the records of the spec. It says nothing of
        # a module that isn't built yet and has no spec. `listed` are the rules that the .cfg of a spec lists, by its name, where that is known.
        # `reader` is the Reader that read the spec. Without one, a call that the spec writes from its parts is refused.
        def initialize(spec, modules, listed = {}, reader: nil)
          @spec = spec
          @modules = modules
          @reader = reader
          homes = modules.map { |mod| Connection.written(mod) }
          @homes = (homes | spec.modules.keys).sort_by { |home| [-home.size, home] }
          @links = Links.new(spec, homes, Connection.kinds(modules))
          @calls = Calls.new(spec, @links, homes, Connection.changed(modules), Connection.touched(modules), Connection.statuses(modules), listed)
        end

        # Raises NoAnswer unless the specs in `folder` connect as Pinky works it out.
        def check(folder)
          refuse_copies(folder)
          problems = problems(folder)
          return if problems.empty?

          lines = problems.first(MOST).map { |unit, line, problem| "  #{File.join(folder, unit)}.tla:#{line}: #{problem}." }
          more = "\n  and #{problems.size - MOST} more" if problems.size > MOST
          raise NoAnswer.new("The specs connect in another way than Pinky works out:\n#{lines.join("\n")}#{more}", next_step(problems))
        end

        # What this spec, or one that it uses, has of a module whose spec is in `folder` and that it doesn't use (RFC 0036, rule 7).
        def copied(folder) = @links.problems.any? ? [] : @links.copied(folder)

        # Raises NoAnswer for a spec, or one that it uses, with its own copy of what another spec says: it checks that copy, not what the other
        # module does (RFC 0036, rule 7).
        def refuse_copies(folder) = Connection.refuse_copies(copied(folder), ->(name) { File.join(folder, "#{name}.tla") }, @modules)

        # `file` gives the path of a module's spec.
        def self.refuse_copies(copied, file, modules)
          return if copied.empty?

          unit = copied.first&.first.to_s
          found = copied.select { |one, *| one == unit }
          homes = found.map { |_, _, home, _| home }.uniq
          path = file.call(unit)
          copy = homes.size > 1 ? "copies of #{Circle.listed(homes.map { |home| Links.snake(home) })}" : "copy of #{Links.snake(homes.first.to_s)}"
          lines = found.map { |_, line, _, what| "  #{path}:#{line}: #{what}." }
          has = found.all? { |_, _, _, what| what.include?(", the records of ") } ? "records" : "records or parts"
          if found.all? { |_, _, _, what| what.include?(", beside what ") }
            raise NoAnswer.new("#{path} uses #{homes.map { |home| file.call(home) }.join(" and ")}, and still has its own copy of parts of #{Circle.listed(homes)}, " \
                               "which can say something else than what #{Circle.listed(homes)} #{homes.size > 1 ? "do" : "does"}.\n#{lines.join("\n")}",
                               "export #{unit} again into another folder#{export_command(unit, modules)}. Then put that file in the place of #{path}, with what you changed there by hand.")
          end
          raise NoAnswer.new("#{path} has #{has} of #{Circle.listed(homes)}, and doesn't use #{homes.map { |home| file.call(home) }.join(" or ")}, so it checks its own #{copy} " \
                             "instead of what #{Circle.listed(homes)} #{homes.size > 1 ? "do" : "does"}.\n#{lines.join("\n")}",
                             "export #{unit} again into another folder#{export_command(unit, modules)}. Then put that file in the place of #{path}, with what you changed there by hand.")
        end

        # The command that exports a module's spec, when its code is there.
        def self.export_command(unit, modules)
          mod = modules.find { |one| Connection.written(one) == unit }
          kind = Connection.classes(mod).find { |one| one < Pinky::Aggregate } if mod
          ", pnk export tla #{kind} --to tmp/spec" if kind
        end

        # What is wrong, each with its module and its line.
        def problems(folder)
          problems = @links.problems
          return problems if problems.any?

          # The calls are read through the links.
          reader = @reader
          @calls.problems(reader && Export::Halves.new(@spec, @modules, reader, folder))
        end

        # The rules of other specs that this one doesn't check, since they read records that it doesn't have.
        def unchecked = @calls.unchecked

        # What the connection rests on and nobody has checked: a rule that isn't written yet, an environment that is narrower than it may
        # be, a flow that no spec has whole, or one that is here without the records that its code reads.
        def remarks = @calls.remarks

        # The flows of other modules that the spec has half of, as Calls::Named, once `check` or `asked` has found no problem.
        def halves = @calls.halves

        # Where Neighbours_change is narrower than what the export writes, once `check` or `asked` has found no problem: conformance
        # compares it with what the other modules do (RFC 0016, "Exporting a slice").
        def narrower = @calls.narrower

        # What each call of Operations takes, as Calls::Asked. Raises NoAnswer as `check` does: in a spec that connects in another way, a
        # call or a type could be missing.
        def asked(folder)
          check(folder)
          @calls.asked
        end

        # A module's name as a spec writes it.
        def self.written(mod) = mod.name.to_s.gsub("::", "_")

        # An aggregate of the code, as the specs name it.
        def self.owned(kind)
          Links::Owned.new(home: kind.name.to_s.rpartition("::").first.gsub("::", "_"), name: Internal::Names.id_of(kind).name.delete_suffix("_id"))
        end

        # Every aggregate of the code, by its name in the specs.
        def self.kinds(modules) = aggregates(modules).map { |one| owned(one) }

        # The status of each aggregate that has one: the field's name, and every value of it.
        def self.statuses(modules)
          aggregates(modules).filter_map { |one| one.machine&.then { |machine| [owned(one), [machine.name.to_s, machine.statuses.map(&:to_s)]] } }.to_h
        end

        def self.aggregates(modules) = modules.flat_map { |mod| classes(mod).select { |one| one < Pinky::Aggregate } }

        # Every class that a module of the code defines, private ones too.
        def self.classes(mod)
          # escape: only a private method of the module knows its private constants.
          mod.__send__(:_inside).select { |name| mod.const_defined?(name, false) }.map { |name| mod.const_get(name, false) }.grep(Class)
        end

        # What each call of the code changes.
        def self.changed(modules) = calls(modules) { |operations| operations.reject { |one| one.verb == :reads } }

        # What each call of the code changes or reads.
        def self.touched(modules) = calls(modules) { |operations| operations }

        # The aggregates of the operations that the block keeps, for each call that has any.
        def self.calls(modules)
          pairs = modules.flat_map do |mod|
            mod.exposes.map do |name|
              # escape: a module says what a name stands for in a private method, as its calls do.
              call = mod.__send__(:_operation, name)
              [Calls::Named.new(home: written(mod), name: call.name.to_s.split("::").last.to_s), yield(operations(call)).map { |one| owned(one.aggregate) }.uniq]
            end
          end
          pairs.to_h.reject { |_, owned| owned.empty? }
        end

        def self.operations(call)
          return call.parts.map(&:operation) if call < Pinky::Flow

          call < Pinky::Operation ? [call] : Array.new
        end

        private

        def next_step(problems)
          said = problems.map { |_, _, problem| problem }
          return "write these the way that pnk export tla does, then run this again." if said.all? { |one| one.include?(Calls::FORM) }
          return "correct these lines, then run this again." unless said.all? { |one| one.include?(Calls::LATER) }

          "check these in the spec of the module that declares them, which has all their records."
        end
      end
    end
  end
end
