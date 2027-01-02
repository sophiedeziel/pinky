# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Design
        # What the .cfg of a spec may hold: how much TLC tries, and nothing that changes what it checks (RFC 0016, "Checking a spec").
        # TLC lets a .cfg do more, and some of it hides mistakes: a VIEW merges states, a constraint can cut out the state that breaks a
        # rule, and a definition put in the place of a rule or an action checks something else.
        class Allowed
          RULES = %i[rule step_rule run_rule].freeze
          # What a .cfg may say besides its constants and its rules.
          START = [%w[INIT Init], %w[NEXT Next]].freeze
          WHOLE = [%w[SPECIFICATION Spec]].freeze
          PROPERTIES = %w[PROPERTY PROPERTIES].freeze
          private_constant :RULES, :START, :WHOLE, :PROPERTIES

          # A limit that the .cfg gives a smaller number, such as MaxKey = 3: the design is never checked with its own.
          Untried = Data.define(:name, :of, :given, :own) do
            # @implements Untried

            def to_s = "#{name}#{" of #{of}" if of} was checked as #{shown(given)}, never as #{shown(own)}, its value in the spec"

            private

            def shown(number) = "#{"-" if number.negative?}#{Search::Result.grouped(number.abs)}"
          end

          # `contents` are those of the spec, `settings` its .cfg.
          def initialize(spec, contents, settings)
            @spec = spec
            @settings = settings
            own = [spec.name, "#{spec.name}Requirements"]
            @items = contents.items.select { |item| own.include?(item.unit) }
            @untried = [] #: Array[Untried] # escape: Steep has to be told what an empty list is for.
          end

          # Each limit that the .cfg makes smaller, once `check` has run.
          attr_reader :untried

          # Raises NoAnswer for the first line that the .cfg may not hold, or for a rule that it doesn't list.
          def check
            check_start
            @settings.said.each { |keyword, name, line| check_said(keyword, name, line) }
            @settings.given.each_value { |given| check_given(given) }
            check_listed
          end

          # The rules about "eventually" that the .cfg lists, by name.
          def eventually = listed.select { |name| uses(name).include?(:run_rule) }

          # The name of the bound on steps, such as Within_steps, or nil.
          def constraint
            found = @settings.said.find { |keyword, *| keyword.start_with?("CONSTRAINT") } or return
            found[1]
          end

          # The bound on steps, as N of TLCGet("level") <= N, or nil.
          def bound
            name = constraint or return
            @spec.root.definitions.find { |one| one.name == name }&.body&.parts&.last&.value.then { |most| most.is_a?(Integer) ? most : nil }
          end

          # The .cfg without its bound, for a run that checks only these rules.
          def unbounded(rules) = config(bound: false, invariants: [], properties: rules)

          # Whether TLC runs Spec, with its fairness, and not Init and Next alone.
          def whole? = @settings.said.any? { |keyword, name, _| keyword == "SPECIFICATION" && name == "Spec" }

          # The .cfg for a run that looks for a state that breaks `invariant` alone: INIT Init and NEXT Next, without the bound, as a rule about
          # "eventually" was checked.
          def reach(invariant)
            start = [["INIT", "Init", 0], ["NEXT", "Next", 0]] #: Array[[String, String, Integer]] # escape: Steep reads a list of lists, and not of three.
            config(bound: false, invariants: [invariant], properties: [], start:)
          end

          # The .cfg for the run with the checks (Checks): INIT Init and NEXT `next_action`, these invariants too, and no rule about "eventually". Those
          # are checked with Spec and its fairness, in a run of their own.
          def checked(invariants, next_action:)
            start = [["INIT", "Init", 0], ["NEXT", next_action, 0]] #: Array[[String, String, Integer]] # escape: Steep reads a list of lists, and not of three.
            config(bound: true, invariants: [*@settings.rules.keys, *invariants], properties: listed - @settings.rules.keys - eventually, start:)
          end

          # Whether TLC is to report a state from which no step can be taken.
          def deadlock? = @settings.said.none? { |keyword, name, _| keyword == "CHECK_DEADLOCK" && name == "FALSE" }

          # The rules of the spec's own file that the .cfg lists as invariants: those of its aggregates, and not the requirements.
          def own_rules = @settings.rules.keys.select { |name| @items.any? { |item| item.name == name && item.unit == @spec.name && item.uses.include?(:rule) } }

          private

          def file = @settings.file

          def refuse(line, problem, next_step) = raise(NoAnswer.new("#{file}:#{line}: #{problem}", next_step))

          def check_start
            pairs = @settings.said.filter_map { |keyword, name, _| [keyword, name] if %w[INIT NEXT SPECIFICATION].include?(keyword) }
            return if [START, WHOLE].include?(pairs.sort)

            raise NoAnswer.new("#{file} doesn't say INIT Init and NEXT Next, or SPECIFICATION Spec, and nothing else, so TLC would check something else than the spec.",
                               "write INIT Init and NEXT Next in it, as pnk export tla does.")
          end

          def check_said(keyword, name, line)
            case keyword
            when "INIT", "NEXT", "SPECIFICATION" then nil
            when "CONSTRAINT", "CONSTRAINTS" then check_constraint(name, line)
            when "CHECK_DEADLOCK"
              return if name == "FALSE"

              refuse(line, "CHECK_DEADLOCK #{name} would count an app that can stop as a mistake.", "write CHECK_DEADLOCK FALSE, as pnk export tla does.")
            when "PROPERTY", "PROPERTIES" then check_rule(name, line)
            else
              refuse(line, "#{[keyword, name].join(" ").strip} would change what TLC checks, and only how much it tries may be said here. Such a line can hide a broken rule.",
                     "take it out of #{file}.")
            end
          end

          # One bound, of one form: any other constraint can cut out the state that breaks a rule. With aboard < 3, TLC never sees a full ferry.
          def check_constraint(name, line)
            first = @settings.said.find { |keyword, *| keyword.start_with?("CONSTRAINT") }
            bound = @items.find { |item| item.unit == @spec.name && item.name == name && item.uses.include?(:bound) }
            return if bound && first == [first&.first, name, line]

            what = bound ? "a second CONSTRAINT, #{name}," : "the CONSTRAINT #{name}"
            refuse(line, "#{what} can cut out the state that breaks a rule. The only one that Pinky takes is a bound on steps, " \
                         "one definition that is exactly TLCGet(\"level\") <= N.",
                   "write Within_steps == TLCGet(\"level\") <= 5 in #{@spec.name}.tla, and CONSTRAINT Within_steps alone in #{file}, as pnk export tla does.")
          end

          def check_rule(name, line)
            return if uses(name).intersect?(RULES)

            refuse(line, "#{name} isn't a rule of #{@spec.name}.tla or of #{@spec.name}Requirements.tla, so TLC would check something else than the requirements.",
                   "list only rules there.")
          end

          # A constant is given a value, or a definition that is one. A definition is given a number only when it is a limit, such as MaxKey,
          # and only a smaller one: between 0 and the spec's own. A larger one would let a rule such as aboard <= Cap hold that the spec breaks.
          def check_given(given)
            unit = given.of ? @spec.modules[given.of] : @spec.root
            refuse(given.line, "#{given.of} isn't a spec that #{@spec.name}.tla uses.", "correct the name, or take the line out.") unless unit
            return check_constant(given) if unit.constants.key?(given.name)

            definition = unit.definitions.find { |one| one.name == given.name }
            refuse(given.line, "#{given.name} is no constant of #{unit.name}.tla, so TLC would put something else in its place.", "take the line out.") unless definition
            own = number(definition.body, unit.name) if definition.parameters.empty?
            smaller = number_given(given)
            if own && smaller && smaller.abs <= own.abs && (smaller.zero? || (smaller.positive? == own.positive?))
              @untried << Untried.new(name: given.name, of: given.of, given: smaller, own:) if smaller != own
              return
            end

            larger = " #{smaller} isn't between 0 and its own #{own}." if own && smaller
            refuse(given.line, "#{given.name} is a definition, and the .cfg may put only a smaller number in the place of a limit, such as MaxKey.#{larger} " \
                               "Anything else would check another rule or another action than the spec has.",
                   "take the line out of #{file}, or give #{given.name} a number between 0 and the one in the spec.")
          end

          def check_constant(given)
            return unless given.arrow
            return if given.value.is_a?(Export::Values::Named) && value?(given.value.name)

            refuse(given.line, "#{given.name} <- #{given.value} isn't a definition of #{@spec.name}.tla without parameters.", "give it a value, or such a definition.")
          end

          # The number that the .cfg gives, itself or through a definition of the spec, or nil.
          def number_given(given)
            return (given.value if given.value.is_a?(Integer)) unless given.arrow

            named = given.value.is_a?(Export::Values::Named) && @spec.root.definitions.find { |one| one.name == given.value.name }
            named && named.parameters.empty? ? number(named.body, @spec.name) : nil
          end

          def value?(name) = @spec.root.definitions.any? { |one| one.name == name && one.parameters.empty? }

          # A whole number, with no constant and no variable in it, or nil.
          def number(body, unit)
            found = Evaluator.new(@spec).evaluate(body, unit:)
            found if found.is_a?(Integer)
          rescue Evaluator::Unevaluated, Evaluator::Values::Unclear, Evaluator::Unfollowed, ArgumentError, KeyError
            nil
          end

          # Every rule of the spec and of its requirements, but one that another rule uses: that one is checked with it.
          def check_listed
            rules = @items.select { |item| item.uses.intersect?(RULES) && !item.uses.include?(:of_rule) && !item.uses.include?(:spec) }
            missing = rules.reject { |item| listed.include?(item.name) }
            return if missing.empty?

            lines = missing.map { |item| "  #{File.join(File.dirname(file), item.unit)}.tla:#{item.line}: #{item.name}" }
            raise NoAnswer.new("#{file} doesn't list these rules, so TLC wouldn't check them:\n#{lines.join("\n")}",
                               "list each one in #{file}: a rule about a state under INVARIANTS, any other under PROPERTIES.")
          end

          def listed = @settings.rules.keys + @settings.said.filter_map { |keyword, name, _| name if PROPERTIES.include?(keyword) }
          def uses(name) = @items.find { |item| item.name == name }&.uses || []

          def config(bound:, invariants:, properties:, start: nil)
            kept = @settings.said.reject { |keyword, *| (keyword.start_with?("CONSTRAINT") && !bound) || PROPERTIES.include?(keyword) || (start && %w[INIT NEXT SPECIFICATION].include?(keyword)) }
            kept = [*start, *kept] if start
            lines = kept.map { |keyword, name, _| [keyword, name].join(" ").strip }
            lines += ["INVARIANTS", *invariants.map { |name| "  #{name}" }] if invariants.any?
            lines += ["PROPERTIES", *properties.map { |name| "  #{name}" }] if properties.any?
            lines += ["CONSTANTS", *@settings.given.each_value.map { |given| "  #{written(given)}" }] if @settings.given.any?
            "#{lines.join("\n")}\n"
          end

          def written(given) = "#{given.name} #{given.arrow ? "<-" : "="}#{"[#{given.of}]" if given.of} #{value(given.value)}"

          def value(value)
            case value
            when Array then "{#{value.map { |one| value(one) }.join(", ")}}"
            when String then "\"#{value}\""
            else value.to_s
            end
          end
        end
      end
    end
  end
end
