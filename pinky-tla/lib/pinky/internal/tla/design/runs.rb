# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Design
        # What TLC says of the actions: how often each one ran, and the run that breaks a rule. TLC names a branch of Operations or
        # Environment by its place in the spec, and Pinky by the action that the branch calls.
        class Runs
          # The numbers of TLC's messages: tlc2.output.EC.
          COVERAGE_STARTS = 2201
          COVERAGE_OF_NEXT = 2772
          STATE = 2217
          STUTTERING = 2218
          BACK_TO = 2122
          # <Operations line 140, col 1 to line 140, col 10 of module Crossings (150 6 155 72)>: 1584:2720
          COVERED = /\A<(\w+) line (\d+), col \d+ to line \d+, col \d+ of module (\w+)(?: \((\d+) \d+ \d+ \d+\))?>: (\d+):(\d+)\z/
          # 3: <Operations line 150, col 6 to line 155, col 72 of module Crossings>
          STEP = /\A(\d+): <(?:(Initial predicate)|(\w+) line (\d+), col \d+ to line \d+, col \d+ of module (\w+))>\z/
          BRANCHED = %w[Operations Environment Next].freeze
          private_constant :COVERAGE_STARTS, :COVERAGE_OF_NEXT, :STATE, :STUTTERING, :BACK_TO, :COVERED, :STEP, :BRANCHED

          def initialize(spec)
            @spec = spec
            @reached = Hash.new.compare_by_identity
            @branches = BRANCHED.flat_map { |name| definition(name)&.then { |one| branches(one.body) } || [] }
          end

          # The actions that the spec has, by name, in the order of Operations and Environment.
          def actions = @branches.filter_map { |branch| action(branch) }.uniq

          # The actions of Environment: the calls of other modules.
          def environment
            found = definition("Environment") or return []
            branches(found.body).filter_map { |branch| action(branch) }.uniq
          end

          # Those of `actions` that never ran in this run of TLC, by what its last coverage says. Raises NoAnswer without one.
          def never_ran(messages)
            unless messages.all.any? { |message| message.code == COVERAGE_STARTS }
              raise NoAnswer.new("TLC didn't say how often each action ran.", "run this again. If it happens again, tell Pinky's maintainers.")
            end

            ran = moves(messages)
            actions.select { |name| ran[name].zero? }
          end

          # How many moves each action made, by the last coverage that TLC wrote: the states that it found with it, also those that it
          # had seen before. Empty before the first coverage, and 0 for an action that it doesn't name.
          def moves(messages)
            ran = Hash.new(0) #: Hash[String, Integer] # escape: Steep has to be told what the counts are of.
            last = messages.all.rindex { |message| message.code == COVERAGE_STARTS } or return ran

            messages.all.drop(last).select { |message| message.code == COVERAGE_OF_NEXT }.each do |message|
              found = message.text.match(COVERED) or next
              name = named(found[1].to_s, found[3].to_s, (found[4] || found[2]).to_i)
              ran[name] += found[6].to_i if name
            end
            ran
          end

          # For each constant of the spec, how many \E in these actions take their values from it, directly or through the specs that the
          # spec uses. Each value less of the first ones leaves out the most moves.
          def constants(names)
            counts = Hash.new(0) #: Hash[String, Integer] # escape: the same.
            starts = @branches.select { |branch| names.include?(action(branch)) }.map { |branch| [branch, @spec.root, nil] } #: Array[reach] # escape: Steep reads a list of lists.
            walk(starts) do |expression, unit, given|
              set = expression.parts.first if expression.form == :exists
              walk([[set, unit, given]]) { |part, *| counts[part.value.to_s] += 1 if part.form == :constant } if set
            end
            counts
          end

          # The run that breaks a rule, as lines: each step with its action, and the variables that it changed.
          def run(messages)
            before = {} #: Hash[String, String] # escape: the same.
            messages.all.filter_map do |message|
              case message.code
              when STATE then step(message.lines.map(&:strip).reject(&:empty?), before)
              when STUTTERING then "  #{message.text.to_i}. Nothing changes from here on."
              when BACK_TO then "  #{message.text.to_i}. Back to state #{message.text[/state:? (\d+)/i, 1] || message.text}: the run repeats from there."
              end
            end.flatten
          end

          private

          def definition(name) = @spec.root.definitions.find { |one| one.name == name }

          # The branches of a definition that is made of \/, with those of the definitions in it that are, such as Operations in Next.
          def branches(body)
            return body.parts.flat_map { |part| branches(part) } if body.form == :operator && body.value == "\\/"
            return [] if body.form == :operator && body.value == "FALSE"
            return branches(definition(body.value.to_s)&.body || body) if body.form == :call && BRANCHED.include?(body.value) && body.parts.empty?

            [body]
          end

          # What a branch calls, with \E around it, or where it is.
          def action(branch)
            inner = branch
            inner = inner.parts.last || inner while %i[exists let].include?(inner.form) && inner.parts.any?
            inner.form == :call ? inner.value.to_s : "the branch at line #{branch.line} of #{@spec.name}.tla"
          end

          # The action that TLC means: by its place, where it names a definition that has branches, or else by what the branches call,
          # directly or not. A definition that several actions call says nothing of which one ran, so it gives none.
          def named(definition, unit, line)
            if unit == @spec.name && BRANCHED.include?(definition)
              branch = @branches.find { |one| one.line == line } || (@branches.first if @branches.one?)
              return branch && action(branch)
            end

            names = @branches.select { |branch| reached(branch).include?([unit, definition]) }.map { |branch| action(branch) }.uniq
            names.first if names.one?
          end

          # Each expression in these, and in each definition that they call, directly or not, once, with its module. `given` says which
          # constants of the spec each constant of that module stands for, by the INSTANCE … WITH that led there: nil in the spec itself.
          # A constant is yielded with the name of the spec's.
          def walk(starts)
            look = starts.dup
            seen = {} #: Hash[untyped, bool] # escape: the same.
            until look.empty?
              expression, unit, given = look.pop || break
              if expression.form == :constant && given
                given.fetch(expression.value.to_s, []).each { |name| yield Spec::Expression.new(form: :constant, value: name, parts: [], definitions: [], line: expression.line), unit, given }
              else
                yield expression, unit, given
              end
              if expression.form == :call && (called = within(unit, expression.value.to_s, given))
                key = [called[1].name, called[0].name, called[2]]
                look << [called[0].body, called[1], called[2]] unless seen[key]
                seen[key] = true
              end
              look.concat(expression.parts.map { |part| [part, unit, given] })
              look.concat(expression.definitions.map { |one| [one.body, unit, given] })
            end
          end

          # The definition that a name means in a module, as `find` does, with its module and what its constants stand for.
          def within(unit, name, given)
            first, rest = name.split("!", 2)
            if rest
              instance = unit.instances.find { |one| one.name == first } or return
              other = @spec.modules[instance.of] or return
              return within(other, rest.to_s, through(instance, unit, given))
            end

            own = unit.definitions.find { |one| one.name == name } and return [own, unit, given]

            unit.extends.each { |other| (found = @spec.modules[other]&.then { |one| within(one, name, given) }) and return found }
            unit.instances.reject(&:name).each { |instance| (found = @spec.modules[instance.of]&.then { |one| within(one, name, through(instance, unit, given)) }) and return found }
            nil
          end

          # What each constant of an instanced module stands for: the constants of the spec that its value in WITH reads.
          def through(instance, unit, given)
            instance.with.transform_values do |value|
              names = [] #: Array[String] # escape: the same.
              walk([[value, unit, given]]) { |part, *| names << part.value.to_s if part.form == :constant }
              names.uniq
            end
          end

          # Every definition that a branch calls, directly or not, as its module and its name.
          def reached(branch)
            @reached[branch] ||= begin
              found = [] #: Array[[String, String]] # escape: Steep has to be told what an empty list is for.
              look = [[branch, @spec.root]] #: Array[[Spec::Expression, Spec::Unit]] # escape: the same.
              until look.empty?
                expression, unit = look.pop || break
                if expression.form == :call && (called = find(unit, expression.value.to_s)) && !found.include?([called.last.name, called.first.name])
                  found << [called.last.name, called.first.name]
                  look << [called.first.body, called.last]
                end
                look.concat(expression.parts.map { |part| [part, unit] })
                look.concat(expression.definitions.map { |one| [one.body, unit] })
              end
              found
            end
          end

          # The definition that a name means in a module, with the module that has it: through a named INSTANCE, or in what it EXTENDS
          # or uses without a name.
          def find(unit, name)
            first, rest = name.split("!", 2)
            if rest
              instance = unit.instances.find { |one| one.name == first } or return
              other = @spec.modules[instance.of] or return
              return find(other, rest.to_s)
            end

            own = unit.definitions.find { |one| one.name == name } and return [own, unit]

            [*unit.extends, *unit.instances.reject(&:name).map(&:of)].lazy.filter_map { |other| @spec.modules[other]&.then { |one| find(one, name) } }.first
          end

          def step(lines, before)
            found = lines.first.to_s.match(STEP) or return lines.map { |line| "  #{line}" }

            name = found[2] ? "Init" : named(found[3].to_s, found[5].to_s, found[4].to_i) || found[3].to_s
            # A long value goes on over the lines after it.
            joined = lines.drop(1).slice_before { |line| line.start_with?("/\\ ") }.map { |parts| parts.join(" ") }
            state = joined.to_h { |line| [line[/\A\/\\ (\w+) =/, 1] || line, line.delete_prefix("/\\ ")] }
            changed = state.reject { |variable, value| before[variable] == value }
            before.replace(state)
            ["  #{found[1]}. #{name}", *changed.values.map { |value| "       #{value}" }]
          end
        end
      end
    end
  end
end
