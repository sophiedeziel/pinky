# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      module Conformance
        # What the code has of the things that a spec is about: the calls of its module, and the aggregate of each variable.
        class Code
          def initialize(spec, modules)
            @root = spec.root
            @modules = modules
            @links = Connection::Links.new(spec, modules.map { |mod| Connection.written(mod) }, Connection.kinds(modules))
            @module = modules.find { |mod| Connection.written(mod) == spec.name }
          end

          # The operations and flows of the module, by their names, and those that anyone may call.
          def own = @own ||= (mod = @module) ? Connection.classes(mod).select { |one| one < Pinky::Operation || one < Pinky::Flow }.to_h { |one| [Export::Names.short(one), one] } : {}
          # escape: a module says what a name stands for in a private method, as its calls do.
          def exposed = @exposed ||= (mod = @module) ? mod.exposes.map { |name| mod.__send__(:_operation, name) } : []

          # Every operation of the app, by the name that the spec has for it: a part can be another module's.
          def operations = @operations ||= @modules.flat_map { |mod| Connection.classes(mod) }.select { |one| one < Pinky::Operation }.to_h { |one| [called(one), one] }

          # The names of every flow of the app, as the spec would write them.
          def flows = @flows ||= @modules.flat_map { |mod| Connection.classes(mod) }.select { |one| one < Pinky::Flow }.map { |one| called(one) }

          # The operations of the app that change a record of this aggregate, and the flows that do so in two parts or more, as the spec would write them.
          def changing(kind) = operations.values.select { |one| one.verb == :changes && one.aggregate == kind }

          def twice(kind)
            all = @modules.flat_map { |mod| Connection.classes(mod) }.select { |one| one < Pinky::Flow }
            all.select { |flow| flow.parts.count { |part| part.operation.verb == :changes && part.operation.aggregate == kind } > 1 }.map { |flow| called(flow) }
          end

          # The aggregates of the code that the spec has the records of, each with its variable.
          def kinds
            @kinds ||= begin
              known = @modules.flat_map { |mod| Connection.classes(mod).select { |one| one < Pinky::Aggregate } }.to_h { |kind| [Connection.owned(kind), kind] }
              (@root.variables.keys - outside).to_h { |variable| [variable, known[@links.owner(@root, variable)]] }
            end
          end

          def held = kinds.values.compact

          # The variables that stand for something outside the app.
          def outside = @links.outside(@root)

          # A class as the spec calls it: what belongs to another module carries that module's name.
          def called(named)
            home = named.name.to_s.rpartition("::").first.gsub("::", "_")
            home == @root.name ? Export::Names.short(named) : "#{home}_#{Export::Names.short(named)}"
          end

          # A name that the spec writes, in the code's words: a part of another spec, Passes!UseRide_allowed, is Passes_UseRide_allowed.
          def from_spec(called)
            first, rest = called.split("!", 2)
            instance = @root.instances.find { |one| one.name == first } if rest
            instance ? "#{instance.of}_#{rest}" : called
          end

          # The other way: Passes_UseRide_allowed is Passes!UseRide_allowed in a spec that uses Passes.tla. Any other name stays as it is.
          def in_spec(name)
            instance = @root.instances.find { |one| one.name && name.start_with?("#{one.of}_") }
            instance ? "#{instance.name}!#{name.delete_prefix("#{instance.of}_")}" : name
          end

          # Every call that anyone may make and that writes a record of the spec: the branches of Operations, and the operations and flows of
          # other modules that write one (RFC 0016, "Conformance").
          def writers
            @writers ||= @modules.flat_map { |mod| mod.exposes.map { |name| mod.__send__(:_operation, name) } }
                                 .select { |one| (one < Pinky::Operation || one < Pinky::Flow) && written(one).intersect?(held) }
          end

          # The aggregates that the start states of this module have records of: those of the spec, and those that its writers touch. One
          # set for the module, so that every row is tried from the same states.
          def starts
            @starts ||= [*held, *writers.flat_map { |one| one < Pinky::Flow ? one.parts.map { |part| part.operation.aggregate } : [one.aggregate] }].uniq
          end

          # The aggregates that a call changes.
          def written(call)
            return [] if call < Pinky::Listing

            (call < Pinky::Flow ? call.parts.map(&:operation) : [call]).reject { |one| one.verb == :reads }.map(&:aggregate).uniq
          end
        end
      end
    end
  end
end
