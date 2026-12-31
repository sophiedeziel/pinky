# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # The calls of other modules that a spec writes itself, from the parts whose records it has (RFC 0016, "Flows"), compared with what the
        # export writes for them now. The export's own code writes them again, from the declarations and the names in the file, and SANY reads
        # both. So comments, layout and the names after \E can differ, and nothing else but what `named` lists.
        class Halves
          NAME = "PinkyHalves"
          private_constant :NAME

          # A Scope whose names are those of a file that is there. It asks nothing of the prover.
          class There < Scope
            def initialize(slice, code, used, root)
              super(slice, code, used)
              @root = root
              @types = {}
              plain! if root.constants.key?("OtherKinds")
              # Nothing inside a half can have a name of the file. A limit and an …_any_… are written again under their own names, to compare them.
              [*root.constants.keys, *root.variables.keys, *root.definitions.map(&:name)].grep_v(/\ALimit_|_any_/).each { |name| names.take(name) }
            end

            # The type of each constant that the export declares for the halves, by its name in the file.
            attr_reader :types

            def constant(name, field, _hints, within: false)
              found = @root.constants.keys.find { |one| one.sub(/__\d+\z/, "") == name } || raise(NoAnswer.new("it has no constant #{name}, which the export has there", "declare it."))
              @types[found] = { String => "STRING", Integer => "Int" }.fetch(field.type, "AnyId")
              found
            end

            def assumptions = Writer.assumptions(Writer.sets(self)) + @types.map { |name, type| "ASSUME #{name} \\subseteq #{type}" }

            # Only the postconditions of a whole flow need it.
            def origin(_parts, _source) = nil
            def define(name, ...) = super("Half_#{name}", ...)

            def any = plain? ? ["AnyId == #{Writer.sets(self).join(" \\cup ")}"] : []

            # What the export writes under this name.
            def text_of(name) = [*any, *Writer.given(self), *numbers.definitions, *definitions.map { |one| one.delete_prefix("Half_") }].find { |one| one.start_with?("#{name} ==") }.to_s.gsub(/\s+/, " ")
          end

          # The parts that are written in the file, by the names that the export gives them.
          class Parts < Operations
            # `written` has the definitions of the file by their names, and `judged` those of them that say what a part does.
            def initialize(scope, records, written)
              super(scope, records)
              @written = written
              @judged = []
            end

            attr_reader :judged

            def hints(_operation, _field) = Export::Values::NONE

            private

            def write_parts(operation)
              name = @scope.called(operation)
              given = ["before", operation.id_name.name, *operation.input.fields.map { |field| field.name.name }]
              allowed = part("#{name}_allowed", given)
              answers = ((@scope.slice.links[operation]&.answers || []) - [operation.id_name]).to_h do |answer|
                found = part("#{name}_#{answer}", given)
                [answer, Operations::Answer.new(definition: found.name, open: opens(operation, found, given).first)]
              end
              return Operations::Parts.new(operation:, allowed: allowed.name, after: nil, opens: [], keeps: nil, answers:) if operation.verb == :reads

              after = part("#{name}_after", given)
              keeps = @written["#{name}_keeps"]&.name
              @judged << keeps if keeps
              Operations::Parts.new(operation:, allowed: allowed.name, after: after.name, opens: opens(operation, after, given), keeps:, answers:)
            end

            # Two values that change places in it would be swapped in the call, and nothing would show it there.
            def part(name, given)
              found = @written[name] || raise(NoAnswer.new("it needs #{name}, which isn't there", "write it."))
              @judged << name
              return found if found.parameters.first(given.size).map { |one| one.sub(/__\d+\z/, "") } == given

              raise NoAnswer.new("#{name} takes #{found.parameters.join(", ")}, and the code gives #{given.join(", ")}, in that order", "correct it.")
            end

            def opens(operation, definition, given)
              definition.parameters.drop(given.size).map do |one|
                called = one.sub(/__\d+\z/, "").delete_prefix("any_")
                write_any(operation, called.delete_prefix("answer_").to_sym, called, "the app")
                Open.new(parameter: one, set: "#{@scope.called(operation)}_any_#{called}")
              end
            end
          end

          # It asks the prover for no values to try.
          class Values < Records
            def hints(_aggregate, _field) = Export::Values::NONE
          end

          # `reader` reads a spec's file, and `folder` is where that of this one is.
          def initialize(spec, modules, reader, folder)
            @spec = spec
            @root = spec.root
            @defined = seen(@root).reverse.flat_map(&:definitions).to_h { |one| [one.name, one] }
            @modules = modules
            @reader = reader
            @folder = folder
          end

          # What is wrong with each of these branches, with its line, by its call. One that is right isn't there.
          def problems(branches)
            wrong = Hash.new
            replaced = tell(wrong, branches) { replaced() }
            return branches.to_h { |branch| [branch.named, [branch.line, replaced]] } if replaced
            return wrong if wrong.any?

            texts = branches.to_h { |branch| [branch, tell(wrong, [branch]) { text(branch.named) }] }.compact
            read = tell(wrong, texts.keys) { read(texts.values) } if texts.any?
            texts.each { |branch, said| compare(branch, said, read)&.then { |problem| wrong[branch.named] = problem } } if read
            wrong
          end

          private

          # Nothing passes when the export can't write it, or SANY can't read it.
          def tell(wrong, branches)
            yield
          rescue NoAnswer => e
            branches.each { |branch| wrong[branch.named] = [branch.line, "can't be compared with the code: #{e.message.split("\nNext: ").first.to_s.gsub(/\s+/, " ").delete_suffix(".")}"] }
            nil
          end

          # A .cfg can put another definition in the place of any that a half names, and nothing in the .tla would show it. So it may only give the
          # constants their values, and a limit a small number (RFC 0016, "Checking a spec"). An export has no .cfg yet when it is compared.
          def replaced
            return unless File.file?(File.join(@folder, "#{@root.name}.cfg"))

            given = beside.values(@root.name).given.values.find { |one| one.of || !@root.constants.key?(one.name) ? !one.name.match?(/\ALimit_(?:minus_)?\d+(?:__\d+)?\z/) : false } or return
            "can't be compared with the code: #{@root.name}.cfg:#{given.line} puts something else in the place of #{given.name}, which is no constant and no limit. Take that line out"
          end

          def beside = Beside.new([@folder], app: Dir.pwd)

          def compare(branch, said, read)
            name = "#{branch.named.home}_#{branch.named.name}"
            here = @defined.fetch(name)
            wanted = read.fetch("Half_#{name}")
            same = here.parameters.map { |one| plain(one) } == wanted.parameters.map { |one| plain(one) }
            line = same ? other(here.body, wanted.body, here.parameters.zip(wanted.parameters).to_h) || other(branch.written, read.fetch("Branch_#{name}").body, Hash.new) : here.line
            return named(here, branch.written) unless line

            action, taken = said.map { |text| text.lines.grep_v(/\A\\\*/).join.delete_prefix("Half_").gsub(/\s+/, " ").strip }
            [line, "says something else here than the code, and only comments, layout and the names after \\E may differ. The export writes #{action}, and in Environment #{taken}"]
          end

          # Everything that a half and its branch name, directly or not, is what the export writes there. A person may change only these, since something else
          # judges each:
          # - what a part says (_allowed, _after and its answers): conformance compares it with the operation, and Keeping its _keeps. Conformance
          #   still refuses a spec with a half, so nothing judges an edit to _allowed, _after or an answer there yet;
          # - what another spec says: Used and Shapes look at its sets, and the rest is compared where it is written;
          # - the values of a constant that the export declares too, with the same ASSUME: the .cfg says how much is tried, and never what is allowed.
          # Each name is also the same kind of thing: with a constant in the place of a definition, the .cfg would say what is allowed.
          def named(here, branch)
            found = [here]
            constants = Array.new
            bodies = [here.body, branch]
            bodies.each do |body|
              parts = [body]
              parts.each { |part| parts.concat(part.parts, part.definitions.map(&:body)) }
              strange = parts.find { |part| %i[constant variable primed].include?(part.form) && !declared.include?(part.value.to_s) }
              return [strange.line, "names #{strange.value}, which is no #{strange.form == :constant ? "constant" : "variable"} of the export#{": it writes #{scope.text_of(strange.value.to_s)}" if @named.key?(strange.value.to_s)}"] if strange

              constants |= parts.select { |part| part.form == :constant }.map { |part| part.value.to_s }
              inside = parts.flat_map(&:definitions).map(&:name)
              names = parts.select { |part| part.form == :call }.map { |part| part.value.to_s }.uniq.reject { |name| name.include?("!") || inside.include?(name) || operations.judged.include?(name) }
              names.each do |name|
                its = @defined.fetch(name)
                next if found.include?(its)

                wanted = @named[name] or return [its.line, "names #{name}, which the export doesn't write there: take it out"]
                line = other_said(its, wanted)
                return [line, "has #{name}, which says something else than the export writes for it: #{scope.text_of(name)}"] if line

                found << its
                bodies << its.body
              end
            end
            assumed(constants, here.line)
          end

          # The constants and the variables that the export declares for the halves.
          def declared = @declared ||= [*Writer.sets(scope), *scope.types.keys, *scope.kinds.values.map(&:variable)]

          # What the file assumes of these constants is what the export writes, no more and no less.
          def assumed(constants, line)
            about = ->(one) { reached(one.body).intersect?(constants) }
            said = seen(@root).flat_map(&:assumptions).select(&about)
            more = said.find { |one| !another?(one.body) && @assumptions.none? { |its| other(one.body, its.body, Hash.new).nil? } }
            return [more.line, "takes values from a constant with another ASSUME than the export writes: take this one out"] if more

            left = @assumptions.select(&about).find { |its| said.none? { |one| other(one.body, its.body, Hash.new).nil? } }
            [line, "takes values from a constant without the ASSUME that the export writes for it: #{scope.assumptions.fetch(@assumptions.index(left).to_i)}"] if left
          end

          # An input of another call can be an id of any kind.
          def another?(body)
            of, type = body.parts
            return false unless of && type && body.value == "\\subseteq"

            of.form == :constant && !declared.include?(of.value.to_s) && type.value == "AnyId"
          end

          # The constants that this is about, also through a definition.
          def reached(body)
            parts = [body]
            names = Array.new
            parts.each do |part|
              its = @defined[part.value.to_s] if part.form == :call && !names.include?(part.value.to_s)
              names << part.value.to_s if %i[call constant].include?(part.form)
              parts.concat(part.parts, part.definitions.map(&:body), [its&.body].compact)
            end
            names
          end

          # The place in a NotFollowed changes with the code around it.
          def other_said(here, wanted)
            return here.line if here.parameters != wanted.parameters
            return other(here.body, wanted.body, Hash.new) unless here.body.value == "NotFollowed" && wanted.body.value == "NotFollowed"

            other(here.body.parts.fetch(1), wanted.body.parts.fetch(1), Hash.new)
          end

          # A name without the number that the export gives to a second one.
          def plain(name) = name.sub(/__\d+\z/, "")

          # The action and its branch, as the export writes them.
          def text(named)
            # escape: a module of the app defines classes of any kind, and this name is one of a call.
            flow = @modules.find { |mod| Connection.written(mod) == named.home }&.const_get(named.name, false) #: untyped
            kind = flow.parts.map(&:operation).find { |one| one.verb != :reads }&.aggregate if flow < Pinky::Flow
            raise NoAnswer.new("the export writes no such call here", "take it out.") unless kind

            found = Slice.of(kind, @modules).flows.find { |one| one.flow == flow } || raise(ArgumentError, "#{flow} is in no slice of #{kind}")
            parts = flow.parts.zip(found.parts).map { |part, taken| Assembly::Taking.new(part:, takes: taken.takes) }
            branch = Assembly.new(scope, operations, scope.called(flow), flow.plan.input.fields, parts).write
            [scope.definitions.pop.to_s, Writer.branch(branch)]
          end

          def scope
            @scope ||= begin
              kinds = Connection.aggregates(@modules).select { |kind| @root.variables.key?(links.called(@root, Connection.owned(kind))) }.sort_by(&:to_s)
              own, others = kinds.partition { |kind| Connection.owned(kind).home == @root.name }
              first = own.first || raise(NoAnswer.new("it has no records of its own module", "write its variables."))
              slice = Slice.of(first, @modules).with(aggregates: own, outside: others.map { |kind| Slice::Outside.new(aggregate: kind, held: true) })
              # escape: nothing asks the prover for the calls, so there is no solver.
              solver = nil #: untyped
              There.new(slice, Code.new(solver, @folder), used, @root)
            end
          end

          def operations = @operations ||= Parts.new(scope, Values.new(scope), @defined)
          # A module, and those whose names it has as if they were its own.
          def seen(unit) = [unit, *[*unit.extends, *unit.instances.reject(&:name).map(&:of)].filter_map { |name| @spec.modules[name] }.flat_map { |other| seen(other) }]
          def homes = @modules.map { |mod| Connection.written(mod) }
          def links = Connection::Links.new(@spec, homes, Connection.kinds(@modules))

          # The numbers in its .cfg say nothing of a call.
          def used
            files = @spec.modules.keys.to_h { |name| [name, "#{name}.tla"] }
            (@root.instances.map(&:of) & homes).map { |name| Used.new(name, files, @spec.modules, Settings.new("#{name}.cfg", ""), home: @root.name, homes:) }
          end

          def read(texts)
            written = texts.flat_map { |action, branch| [action, "Branch_#{action[/^Half_(\w+)/, 1]} ==\n  #{branch.gsub("\n", "\n  ")}"] }
            sets = [*scope.any, *Writer.given(scope), *scope.numbers.definitions].map { |one| "Half_#{one}" }
            text = "---- MODULE #{NAME} ----\nEXTENDS #{@root.name}\n\n#{[*scope.assumptions, *written, *sets, *scope.definitions].join("\n\n")}\n====\n"
            beside.read([NAME], { NAME => text }) { |path| @reader.read(path) }.fetch(NAME).root.then do |unit|
              @assumptions = unit.assumptions
              unit.definitions.to_h { |one| [one.name, one] }.tap { |read| @named = read.transform_keys { |name| name.delete_prefix("Half_") } }
            end
          end

          # The line where these two aren't the same, or nil. `names` has what each name that is bound here is called there.
          def other(here, wanted, names)
            binds = %i[exists all function].include?(here.form)
            named = %i[parameter call].include?(here.form)
            same = [here.form, here.parts.size, here.definitions.size] == [wanted.form, wanted.parts.size, wanted.definitions.size]
            # A name that isn't bound here may not be one that is bound there.
            same &&= here.form == :exists || (named ? names.fetch(here.value) { names.value?(wanted.value) ? nil : here.value } : here.value) == wanted.value
            return here.line unless same

            here.definitions.zip(wanted.definitions).each do |one, its|
              line = one.line if its.nil? || plain(one.name) != plain(its.name) || one.parameters.any?
              line ||= other(one.body, its.body, names) if its
              return line if line

              names = names.merge(one.name => its&.name)
            end
            here.parts.zip(wanted.parts).each_with_index do |(one, its), at|
              line = its && other(one, its, binds && at == 1 ? names.merge(here.value => wanted.value) : names)
              return line if line
            end
            nil
          end
        end
      end
    end
  end
end
