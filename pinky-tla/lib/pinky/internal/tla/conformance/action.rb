# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      module Conformance
        # What an action says of one call: when it is refused, and what every variable becomes on each way through it.
        #
        # Pinky compares an action only when its form gives each variable one value on each way. Nothing can then be left free, so a call
        # that comes to that value is the same for every value. Any other form is NoAnswer, with its line.
        class Action
          # A condition with a label. `names` has what each parameter of the definition around it is given, or is nil in the action itself.
          # What it is given is written with the names of `outer`.
          Condition = Data.define(:label, :body, :names, :outer)

          # One way through the action: what has to hold for it, and the value of each variable after it. A variable that is given twice has
          # to be given the same, which is one more condition.
          Way = Data.define(:conditions, :values)

          # What the names of a called definition stand for, and those around the call.
          Names = Data.define(:given, :outer)
          AFTER = %i[primed unchanged].freeze
          private_constant :Names, :AFTER

          attr_reader :definition, :conditions, :ways

          def initialize(text, root, definition)
            @text = text
            @root = root
            @definition = definition
            @conditions = []
            own_names
            @ways = judged(definition.body, [], nil)
            @ways.each { |way| whole(way) }
          end

          private

          # What is read here is read with the names of the spec and of what it EXTENDS, which share theirs.
          def own_names
            other = @text.foreign(@definition.body, @root) or return
            refuse(@definition, "it uses #{other.name} of #{@text.unit(other).name} through INSTANCE, and names can mean something else there", "write what it says in #{@root.name}.tla")
          end

          # What always has to hold: conditions with a label, and what the variables become.
          def judged(expression, lets, names)
            case expression.form
            when :let then return judged(expression.parts.fetch(0), lets + [expression.definitions], names)
            when :label then return condition(expression, lets, names)
            end
            return joined(expression.parts.map { |part| judged(part, lets, names) }) if operator?(expression, "/\\")
            # It refuses nothing. The export writes it for a part that has no condition.
            return [Way.new(conditions: [], values: {})] if operator?(expression, "TRUE")
            return called(expression, lets, names) if expression.form == :call && !after?(inside(expression, lets))

            refuse(expression, "a condition without a label doesn't say how the call is refused", "give it the label of the refusal, as in full:: …") unless after?(inside(expression, lets))
            refuse(expression, "what the variables become is in another definition", "write it in #{@definition.name} itself") if names
            steps(expression, lets)
          end

          def condition(expression, lets, names)
            body = inside(expression.parts.fetch(0), lets)
            refuse(expression, "#{expression.value} reads the state after the call, and a refusal comes before it", "write it about the state before") if after?(body)
            refuse(expression, "there is a label inside #{expression.value}", "write each condition with a label on its own") if labels?(body)
            @conditions << Condition.new(label: expression.value.to_s.sub(/__\d+\z/, ""), body:, names: names&.given, outer: names&.outer)
            [Way.new(conditions: [], values: {})]
          end

          # The conditions that another definition asks, such as Board_allowed(sailing, sailing_id, passengers).
          def called(expression, lets, names)
            found = (@text.find(@root, expression.value.to_s) unless lets.flatten.any? { |one| one.name == expression.value })
            refuse(expression, "a condition without a label doesn't say how the call is refused", "give it the label of the refusal, as in full:: …") unless found

            judged(found.body, [], Names.new(given: found.parameters.zip(expression.parts.map { |part| inside(part, lets) }).to_h, outer: names))
          end

          # What the variables become. A condition here is one of the way that it is on.
          def steps(expression, lets)
            parts = expression.parts
            case expression.form
            when :let then return steps(parts.fetch(0), lets + [expression.definitions])
            when :unchanged then return [Way.new(conditions: [], values: listed(parts.fetch(0), lets).to_h { |one| [one.value.to_s, one] })]
            when :if
              asked = parts.fetch(0)
              refuse(expression, "an IF about the state after the call", "ask about the state before") if after?(inside(asked, lets))
              held = [inside(asked, lets), denied(inside(asked, lets))]
              return held.each_with_index.flat_map { |condition, at| steps(parts.fetch(at + 1), lets).map { |way| way.with(conditions: [condition, *way.conditions]) } }
            end
            return joined(parts.map { |part| steps(part, lets) }) if operator?(expression, "/\\")
            return parts.flat_map { |part| steps(part, lets) } if operator?(expression, "\\/") && after?(inside(expression, lets))
            return [given(expression, lets)] if operator?(expression, "=") && parts.fetch(0).form == :primed

            body = inside(expression, lets)
            refuse(expression, "what the variables become is in another definition", "write it in #{@definition.name} itself") if expression.form == :call && after?(body)
            refuse(expression, "there is a label on one way only", "write each condition with a label before what the variables become") if labels?(body)
            refuse(expression, "it doesn't give a variable one value", "write variable' = …, with the value that the code stores") if after?(body)
            [Way.new(conditions: [body], values: {})]
          end

          def given(expression, lets)
            variable = expression.parts.fetch(0)
            value = inside(expression.parts.fetch(1), lets)
            refuse(expression, "the new value of #{variable.value} reads the state after the call, so it could be any", "write it from the state before") if after?(value)
            Way.new(conditions: [], values: { variable.value.to_s => value })
          end

          # Every way of one part with every way of each other.
          def joined(parts)
            parts.reduce([Way.new(conditions: [], values: {})]) do |ways, others|
              ways.product(others).map do |one, other|
                twice = one.values.keys & other.values.keys
                same = twice.map { |name| other.values.fetch(name).then { |value| made(:operator, "=", [one.values.fetch(name), value], value.line) } }
                Way.new(conditions: one.conditions + other.conditions + same, values: other.values.merge(one.values))
              end
            end
          end

          def whole(way)
            left = @text.modules.flat_map { |unit| unit.variables.keys }.uniq - way.values.keys
            refuse(@definition, "it doesn't say what #{left.join(" and ")} #{left.size == 1 ? "becomes" : "become"}#{" on each way" if @ways.size > 1}", "add UNCHANGED #{left.size == 1 ? left.first : "<<#{left.join(", ")}>>"}, or the new value") if left.any?
          end

          # The variables of UNCHANGED: one, a list, or the name of either.
          def listed(expression, lets)
            return expression.parts if expression.form == :tuple && expression.parts.all? { |one| one.form == :variable }
            return [expression] if expression.form == :variable

            found = @text.find(@root, expression.value.to_s) if expression.form == :call && lets.flatten.none? { |one| one.name == expression.value }
            found ? listed(found.body, []) : refuse(expression, "UNCHANGED of something else than variables", "name the variables, as in UNCHANGED <<x, y>>")
          end

          # An expression with the LETs around it, so that it can be read on its own.
          def inside(expression, lets) = lets.reverse.reduce(expression) { |body, definitions| Spec::Expression.new(form: :let, value: nil, parts: [body], definitions:, line: expression.line) }
          def denied(expression) = made(:operator, "~", [expression], expression.line)
          def made(form, value, parts, line) = Spec::Expression.new(form:, value:, parts:, definitions: [], line:)

          def operator?(expression, name) = expression.form == :operator && expression.value == name
          def after?(expression) = all(expression).any? { |one| AFTER.include?(one.form) }
          def labels?(expression) = all(expression).any? { |one| one.form == :label }

          # An expression and all that it reads, also in the definitions that it calls.
          def all(expression) = nested(expression) + @text.reach(@text.called(expression, @root)).flat_map { |one| @text.nodes(one) }
          def nested(expression) = [expression, *[*expression.parts, *expression.definitions.map(&:body)].flat_map { |one| nested(one) }]

          def refuse(at, problem, next_step) = raise(NoAnswer.new("#{@root.name}.tla:#{at.line}: Pinky can't compare #{@definition.name} with the code: #{problem}.", "#{next_step}."))
        end
      end
    end
  end
end
