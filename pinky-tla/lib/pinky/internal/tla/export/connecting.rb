# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # Writes a spec that uses others, and compares it with what Pinky works out before anyone gets it. This part needs Java.
        class Connecting
          # `home` is the module of the spec, and `there` those whose specs it uses. `beside` finds them.
          def initialize(home, modules, there, beside)
            @name = Others.written(home)
            @modules = modules
            @there = there.map { |name| Others.written(name) }
            @beside = beside
          end

          # The export that the block writes with these specs, as Used. Or with none of them, and a note, when one has its own copy of what
          # another one has: nothing compares the two.
          def export
            java = Java.find
            reader = Reader.new(java, sany: SANY.new(java, tools: Tools.new(java, library: Tools::ONLY_TO_READ)))
            homes = @modules.map { |mod| Connection.written(mod) }
            units = Hash.new # A spec is read with those that it uses, so one that came with another isn't read again.
            # escape: Steep has to be told what an empty list is for.
            unused = [] #: Array[String]
            @there.each do |name|
              next if units.key?(name)

              spec = @beside.read([name]) { |path| reader.read(path) }.fetch(name)
              units.merge!(spec.modules)
              unused |= spec.left_out
            end
            copy = copied(units, homes)
            return yield([], nil, [copy]) if copy

            files = units.keys.to_h { |name| [name, @beside.file(name).to_s] }
            settings = @there.to_h { |name| [name, @beside.values(name)] }
            used = settings.map { |name, one| Used.new(name, files, units, one, home: @name, homes:, unused:) }
            # What a text says as a spec, before anyone has it.
            read = ->(text) { @beside.read([@name], { @name => text }) { |path| reader.read(path) }.fetch(@name) }
            yield(used, read).tap do |export|
              problems = problems(export.tla, reader, settings.transform_values { |one| one.rules.keys })
              refuse(problems) if problems.any?
            end
          end

          private

          # What to do about the first spec that has records of a module whose spec is there, and doesn't use that one. It was exported before.
          def copied(units, homes)
            links = Connection::Links.new(Spec.new(name: @name, modules: units, left_out: []), homes, Connection.kinds(@modules))
            units.slice(*homes).each_value do |unit|
              held = (unit.variables.keys - links.outside(unit)).map { |variable| links.owner(unit, variable).home }.uniq
              other = (held - [unit.name, *unit.instances.map(&:of)]).find { |home| @beside.file(home) } or next
              file = @beside.file(unit.name)
              return "NOT CONNECTED to #{files}: #{file} has its own copy of what it needs from #{other}, and doesn't use #{@beside.file(other)}. " \
                     "This file has its own copy too, and won't be updated by itself. To connect them, export #{unit.name} again into another folder, put that in the place of #{file} " \
                     "with what was changed there by hand, then export this one again."
            end
            nil
          end

          # Nobody has this text yet, so what SANY says of it is no mistake that a person can correct there.
          def problems(text, reader, listed)
            @beside.read([@name], { @name => text }) { |path| Connection.new(reader.read(path), @modules, listed, reader:).problems(File.dirname(path)) }.fetch(@name)
          rescue NoAnswer => e
            said = e.message.split("\nNext: ").first.to_s.lines(chomp: true).map { |line| "  #{line}" }.join("\n")
            raise NoAnswer.new("#{@name} can't be connected to #{files}. Pinky made a text for it that it can't read back, and wrote no file:\n#{said}",
                               "run this again. If it happens again, take back what was changed by hand in #{files}, or tell Pinky's maintainers if nothing was.")
          end

          def files = @there.map { |name| @beside.file(name) }.join(", ")

          # A person may have changed the other specs since they were exported, and the export only repeats what they say.
          def refuse(problems)
            theirs = problems.reject { |unit, *| unit == @name }
            lines = (theirs.any? ? theirs : problems).map { |unit, line, problem| "  #{"#{@beside.file(unit)}:#{line}: " unless unit == @name}#{problem}." }.uniq.first(5).join("\n")
            if theirs.any?
              raise NoAnswer.new("#{@name} can't be connected, since something in the specs that it uses is wrong or in a form that Pinky doesn't know:\n#{lines}",
                                 "correct that there, then run this again. If nobody changed those files, tell Pinky's maintainers.")
            end

            raise NoAnswer.new("#{@name} can't be connected to #{files}. What it takes from there is in a form that Pinky doesn't know:\n#{lines}",
                               "write those the way that pnk export tla does, then run this again. If nobody changed those files, tell Pinky's maintainers.")
          end
        end
      end
    end
  end
end
