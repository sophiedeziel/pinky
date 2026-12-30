# frozen_string_literal: true

require_relative "connection/links"
require_relative "connection/expansion"
require_relative "connection/shapes"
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
      # What it can't work out is refused too. For now that is half of a flow, whose other half changes records that this spec doesn't
      # have, and two specs that would need each other.
      class Connection
        # How many problems one message names.
        MOST = 10
        private_constant :MOST

        # `modules` are those of the app's code: any of them may have a call that changes the records of the spec. It says nothing of
        # a module that isn't built yet and has no spec.
        def initialize(spec, modules)
          homes = modules.map { |mod| Connection.written(mod) }
          @links = Links.new(spec, homes, Connection.kinds(modules))
          @calls = Calls.new(spec, @links, homes, Connection.changed(modules))
        end

        # Raises NoAnswer unless the specs in `folder` connect as Pinky works it out.
        def check(folder)
          problems = @links.problems + @links.unused(folder)
          problems = @calls.problems if problems.empty? # They are read through the links.
          return if problems.empty?

          lines = problems.first(MOST).map { |unit, line, problem| "  #{File.join(folder, unit)}.tla:#{line}: #{problem}." }
          more = "\n  and #{problems.size - MOST} more" if problems.size > MOST
          raise NoAnswer.new("The specs connect in another way than Pinky works out:\n#{lines.join("\n")}#{more}", next_step(problems))
        end

        # The rules of other specs that this one doesn't check, since they read records that it doesn't have.
        def unchecked = @calls.unchecked

        # What the connection rests on and nobody has checked: a rule that isn't written yet, an environment that is narrower than it may
        # be, a flow that no spec has whole.
        def remarks = @calls.remarks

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

        # Every aggregate of the code.
        def self.kinds(modules)
          modules.flat_map { |mod| classes(mod).select { |one| one < Pinky::Aggregate }.map { |one| owned(one) } }
        end

        # Every class that a module of the code defines, private ones too.
        def self.classes(mod)
          # escape: only a private method of the module knows its private constants.
          mod.__send__(:_inside).select { |name| mod.const_defined?(name, false) }.map { |name| mod.const_get(name, false) }.grep(Class)
        end

        # What each call of the code changes.
        def self.changed(modules)
          pairs = modules.flat_map do |mod|
            mod.exposes.map do |name|
              # escape: a module says what a name stands for in a private method, as its calls do.
              call = mod.__send__(:_operation, name)
              [Calls::Named.new(home: written(mod), name: call.name.to_s.split("::").last.to_s), changes(call)]
            end
          end
          pairs.to_h.reject { |_, owned| owned.empty? }
        end

        def self.changes(call)
          operations = if call < Pinky::Flow then call.parts.map(&:operation)
                       else call < Pinky::Operation ? [call] : Array.new
                       end
          operations.reject { |one| one.verb == :reads }.map { |one| owned(one.aggregate) }.uniq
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
