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

          # The export that the block writes with these specs, as Used. Each copy that one of them, or the export, has of what another spec
          # says is compared with that one.
          def export
            java = Java.find
            reader = Reader.new(java, sany: SANY.new(java, tools: Tools.new(java, library: Tools::LIBRARY)))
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
            files = units.keys.to_h { |name| [name, @beside.file(name).to_s] }
            settings = @there.to_h { |name| [name, @beside.values(name)] }
            used = settings.map { |name, one| Used.new(name, files, units, one, home: @name, homes:, unused:) }
            # What a text says as a spec, before anyone has it.
            read = ->(text) { @beside.read([@name], { @name => text }) { |path| reader.read(path) }.fetch(@name) }
            yield(used, read).tap do |export|
              problems = problems(export, reader, settings.transform_values { |one| one.rules.keys })
              refuse(problems) if problems.any?
            end
          end

          private

          # Nobody has this text yet, so what SANY says of it is no mistake that a person can correct there. What it says of another spec, which
          # is read to be compared with it, is (#518).
          def problems(export, reader, listed)
            # The .cfg that the export writes, and those that are there.
            configs = ->(name) { name == @name ? Settings.new("#{@name}.cfg", export.cfg) : (@beside.values(name) if @beside.file(name)) }
            @beside.read([@name], { @name => export.tla }) { |path| Connection.new(reader.read(path), @modules, listed, reader:, configs:).problems(File.dirname(path)) }.fetch(@name)
          rescue NoAnswer => e
            problem = e.message.split("\nNext: ").first.to_s
            said = problem.lines(chomp: true).map { |line| "  #{line}" }.join("\n")
            theirs = @beside.named(problem).join(" and ")
            unless theirs.empty?
              raise NoAnswer.new("#{@name} can't be connected, since #{theirs} can't be read. Pinky reads it to compare it with this spec: they have records or " \
                                 "flows of the same modules. It wrote no file:\n#{said}", "correct that in #{theirs}, then run this again.")
            end

            raise NoAnswer.new("#{@name} can't be connected to #{files}. Pinky made a text for it that it can't read back, and wrote no file:\n#{said}",
                               "run this again. If it happens again, take back what was changed by hand in #{files}, or tell Pinky's maintainers if nothing was.")
          end

          def files = @there.empty? ? "the specs beside it" : @there.map { |name| @beside.file(name) }.join(", ")

          # A person may have changed the other specs since they were exported, and the export only repeats what they say.
          def refuse(problems)
            theirs = problems.reject { |unit, *| unit == @name }
            lines = (theirs.any? ? theirs : problems).map { |unit, line, problem| "  #{"#{@beside.file(unit)}:#{line}: " unless unit == @name}#{problem}." }.uniq.first(5).join("\n")
            if problems.all? { |_, _, problem| problem.include?(Connection::Copies::DIFFERENT) }
              raise NoAnswer.new("#{@name} can't be exported, since a copy of what one spec says, in another one, says something else:\n#{lines}",
                                 "make the spec and the code say the same, then export again. The export writes each copy from the code.")
            end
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
