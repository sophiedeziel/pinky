# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Contents
        # Finds what each definition of a spec is for.
        class Finder
          # The definitions that every spec has, by the names that RFC 0016 gives them.
          FIXED = { "Init" => :start, "Next" => :next, "Operations" => :operations, "Environment" => :environment }.freeze
          FAIRNESS = %i[weak_fairness strong_fairness].freeze
          RULES = %i[rule step_rule run_rule].freeze
          # What a comparison with the code has to answer for. The others are looked at with what uses them.
          COMPARED = [*RULES, :postcondition, :action, :start, :operations, :environment, :records].freeze
          NOT_YET = "it isn't compared with the code yet"
          private_constant :FIXED, :FAIRNESS, :RULES, :COMPARED, :NOT_YET

          def initialize(spec)
            @spec = spec
            refuse_requirements_left_out
            refuse_other_specs
            @text = Text.new(spec)
            @fixed = Hash.new.compare_by_identity
            FIXED.each { |name, use| @fixed[fixed(name)] = use }
          end

          def items
            check_spec
            refuse_actions_in_requirements
            own = @text.definitions.map { |one| own_uses(one) }
            ruled = reached(@text.definitions.zip(own).filter_map { |one, uses| one if uses&.intersect?([*RULES, :postcondition, :start]) })
            assumed = set(@text.reach(@text.modules.flat_map { |unit| unit.assumptions.flat_map { |one| @text.called(one.body, unit) } }))

            @text.definitions.each_with_index.map do |one, at|
              uses = own.fetch(at)
              uses << :of_rule if ruled.key?(one)
              uses << :of_assumption if assumed.key?(one)
              uses << :value if uses.empty? && one.parameters.empty? && @text.truth?(one) == false
              item(one, uses)
            end + marked_assumptions
          end

          private

          # No definition has what is written in an ASSUME itself.
          def marked_assumptions
            @text.modules.flat_map do |unit|
              unit.assumptions.filter_map do |one|
                marks = @text.marks_in(one.body, unit)
                next if marks.empty?

                Item.new(unit: unit.name, name: one.name || "ASSUME", line: one.line, meaning: "", uses: [:assumption].freeze, marks: marks.freeze, reason: unwritten(marks))
              end
            end
          end

          def set(definitions)
            # escape: an empty hash doesn't say what it will hold.
            found = Hash.new.compare_by_identity #: Hash[Spec::Definition, bool]
            definitions.each { |one| found[one] = true }
            found
          end

          # What a call that a branch makes uses, directly or not.
          def called = @called ||= reached(%w[Operations Environment].map { |name| fixed(name) })

          # What these call, directly or not. One that no other of them calls isn't in it.
          def reached(definitions) = set(@text.reach(definitions.flat_map { |one| @text.calls(one) }))

          def fixed(name)
            @text.find(@spec.root, name) or raise NoAnswer.new("#{@spec.name}.tla has no #{name}, so Pinky can't tell its actions from its rules.",
                                                               "write one, as pnk export tla does.")
          end

          def refuse(unit, line, problem, next_step) = raise(NoAnswer.new("#{unit.name}.tla:#{line}: #{problem}.", next_step))

          def requirements = "#{@spec.name}Requirements"

          # Nothing would say that the rules there aren't read.
          def refuse_requirements_left_out
            name = @spec.left_out.first or return
            raise NoAnswer.new("#{name}.tla doesn't use #{name}Requirements.tla, which is beside it, so nothing reads the rules there.", "write INSTANCE #{name}Requirements in #{name}.tla, after its variables.")
          end

          def refuse_other_specs
            @spec.modules.each_value do |unit|
              other = unit.instances.find { |one| one.of != requirements } or next
              refuse(unit, other.line, "it uses #{other.of}, and Pinky can't compare a spec that uses another module's with the code yet",
                     "nothing to change in the spec: this waits for a later version of Pinky.")
            end
          end

          # They say what must be true, and never how (RFC 0016, "Three layers").
          def refuse_actions_in_requirements
            unit = @spec.modules[requirements] or return
            in_steps = set(@text.reach(@text.definitions.flat_map { |one| @text.called_in_steps(one) }))
            action = @text.definitions.find { |one| @text.unit(one).equal?(unit) && @text.effect?(one) && (called.key?(one) || !in_steps.key?(one)) } or return
            refuse(unit, action.line, "#{action.name} says what happens to a variable, and the requirements never say how",
                   "move it to #{@spec.name}.tla, or write a rule about each step, with [][…]_v.")
          end

          # Any other Spec hides mistakes: Pinky compares Next, and TLC would play something else (RFC 0016, "Checking a spec").
          def check_spec
            found = @text.find(@spec.root, "Spec") or return
            start, steps, *fair = conditions(found.body)
            right = start && steps && found.parameters.empty? && calls?(start, "Init") && steps.form == :always && calls?(steps.parts.fetch(0), "Next") &&
                    listed(steps.parts.fetch(1)) == @text.modules.flat_map { |unit| unit.variables.keys }.uniq.sort && fair.all? { |one| fairness?(one) }
            return if right

            refuse(@text.unit(found), found.line, "Spec isn't Init /\\ [][Next]_vars, with all the variables in vars, and then only fairness", "write it so.")
          end

          def conditions(body) = and?(body) ? body.parts.flat_map { |part| conditions(part) } : [body]
          def and?(body) = body.form == :operator && body.value == "/\\"
          def calls?(expression, name) = expression.form == :call && @text.find(@spec.root, expression.value.to_s).equal?(@text.find(@spec.root, name))

          # The names of the variables in <<x, y>>, in x, or in a definition of either.
          def listed(expression)
            return [expression.value.to_s] if expression.form == :variable
            return expression.parts.map { |one| one.value.to_s }.sort if expression.form == :tuple

            called = @text.find(@spec.root, expression.value.to_s) if expression.form == :call
            called ? listed(called.body) : []
          end

          def fairness?(expression)
            return true if FAIRNESS.include?(expression.form)
            return fairness?(expression.parts.fetch(1)) if expression.form == :all
            return expression.parts.all? { |one| fairness?(one) } if and?(expression)

            called = @text.find(@spec.root, expression.value.to_s) if expression.form == :call
            called ? fairness?(called.body) : false
          end

          # What it is for by itself and as what a branch calls. A rule stays one when a guard asks it too.
          def own_uses(definition)
            fixed = @fixed[definition] and return [fixed]
            return [:spec] if of_spec?(definition)

            effect = @text.effect?(definition)
            uses = [*((effect ? :action : :part) if called.key?(definition)), *shape(definition)]
            uses << rule(definition) if uses.none?(:bound) && definition.parameters.empty? && !effect && @text.truth?(definition)
            uses << :postcondition if definition.name.end_with?("_ensures") && definition.parameters.any? && !effect && @text.truth?(definition) != false
            uses
          end

          # Spec, and what it says of fairness, which TLC takes for granted.
          def of_spec?(definition)
            spec = @text.find(@spec.root, "Spec") or return false
            definition.equal?(spec) || (@text.reach([spec]).any? { |one| one.equal?(definition) } && fairness?(definition.body))
          end

          def shape(definition)
            body = definition.body
            return [] if definition.parameters.any?
            return [:records] if body.form == :record_set
            return [:bound] if bound?(body)
            return [] unless list?(definition)

            [definition.equal?(@text.find(@spec.root, "Outside")) ? :outside : :variables]
          end

          # <<x, y>>, or one variable where TLA+ takes a list of them. Anywhere else, one by itself could be true or false.
          def list?(definition)
            return definition.body.parts.any? if definition.body.form == :tuple
            return false unless definition.body.form == :variable

            definition.name == "Outside" || @text.definitions.any? do |one|
              places = @text.nodes(one).filter_map do |node|
                next node.parts.fetch(1) if node.form == :always

                node.parts.fetch(0) if [:unchanged, *FAIRNESS].include?(node.form)
              end
              places.any? { |place| place.form == :call && @text.find(@text.unit(one), place.value.to_s).equal?(definition) }
            end
          end

          def bound?(body)
            level, most = body.parts
            body.form == :operator && body.value == "<=" && level&.value == "TLCGet" && most&.form == :number
          end

          def rule(definition)
            forms = @text.reach([definition]).flat_map { |one| @text.nodes(one) }.map(&:form)
            return :run_rule if forms.intersect?([:eventually, *FAIRNESS])

            forms.include?(:always) ? :step_rule : :rule
          end

          def item(definition, uses)
            marks = @text.marks(definition)
            Item.new(unit: @text.unit(definition).name, name: definition.name, line: definition.line, meaning: definition.comment,
                     uses: uses.freeze, marks: marks.freeze, reason: reason(definition, uses, marks))
          end

          def reason(definition, uses, marks)
            said = [(unknown(definition) if uses.empty? || unclear?(definition, uses)), unwritten(marks)].compact.join("; ")
            said = kept_open(uses) if said.empty?
            uses.intersect?(RULES) && uses.include?(:part) ? "#{said}. An action uses it too" : said
          end

          def unwritten(marks)
            left = marks.select { |mark| mark.word == "NotFollowed" }
            "a person still has to write #{left.join(", ")}" if left.any?
          end

          # Why it is open although Pinky can tell what it is for, and all of it is written.
          def kept_open(uses)
            return "only TLC checks it, since it is about a whole run" if uses.include?(:run_rule)
            return "Pinky can't compare what is outside the app" if uses.include?(:outside)

            NOT_YET if uses.intersect?(COMPARED)
          end

          # It could be a rule, also when something uses it.
          def unclear?(definition, uses)
            definition.parameters.empty? && !uses.intersect?(%i[action variables outside]) && @text.truth?(definition).nil?
          end

          def unknown(definition)
            why = if @text.effect?(definition) then "it says what happens to a variable, and no branch of Operations or Environment calls it"
                  elsif definition.parameters.any? then "it takes #{definition.parameters.join(", ")}, and no action and no rule uses it"
                  else "it may be true or false, and nothing in it says which"
                  end
            "Pinky can't tell what it is for: #{why}"
          end
        end
      end
    end
  end
end
