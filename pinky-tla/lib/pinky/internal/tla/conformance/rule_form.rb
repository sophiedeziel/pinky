# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      module Conformance
        # The rules about a state that Pinky compares: \A id \in DOMAIN x : P, or several of them joined by /\, or named by another definition. And
        # the postcondition of an operation, Board_ensures(before, after, id, …) == P. And the rules about a step, [][\A id \in DOMAIN x : P]_x.
        #
        # P is read against a closed list. Every node of it is looked at, also in a LET and in what it calls, before anything runs, and
        # whatever isn't on the list is Unlisted. A name means what it does in the module where it is written.
        class RuleForm
          # Why a rule isn't compared, and where. `status` is :open, or :not_built for what the code doesn't have.
          class Unlisted < StandardError
            attr_reader :unit, :line, :status

            def initialize(what, unit:, line:, status: :open)
              super(what)
              @unit = unit
              @line = line
              @status = status
            end
          end

          # What may be read at `id`: a variable, or before and after, whose names stand for :state then. `what` says it, and `fields` are the aggregate's.
          # With `step`, the variable after the step too.
          Reads = Data.define(:what, :variable, :fields, :step)
          private_constant :Reads

          # One \A: the variable, the name that it binds, P, and the module where it is written.
          Each = Data.define(:variable, :id, :body, :unit)

          FORMS = %i[number text field if case set].freeze
          OPERATORS = %w[+ - * \\div % = /= < > <= >= /\\ \\/ ~ => .. \\in \\notin \\cup \\cap \\ TRUE FALSE Int Nat STRING Len Blank].freeze
          private_constant :FORMS, :OPERATORS

          # `fields` has the names of the fields of each variable's aggregate, its status among them, or nil when the code has no such aggregate.
          def initialize(text, fields)
            @text = text
            @fields = fields
          end

          # Every \A of a rule. Raises Unlisted.
          def read(definition) = outer(definition.body, @text.unit(definition), [definition])

          # Every \A of a rule about each step. Raises Unlisted.
          def read_steps(definition) = steps(definition.body, @text.unit(definition), [definition])

          # Raises Unlisted for a postcondition that isn't on the list. `id` is the parameter that has the id, and the first two have the states.
          def check_postcondition(definition, id, fields)
            names = definition.parameters.each_with_index.to_h { |name, at| [name, at < 2 ? :state : :value] }.merge(id => :id)
            inner(definition.body, @text.unit(definition), Reads.new(what: "before[#{id}] or after[#{id}]", variable: nil, fields:, step: false), names, [], [definition])
          end

          private

          # Beside a [][…]_v, a rule about a state would only be about the first one.
          def steps(expression, unit, from)
            return expression.parts.flat_map { |part| steps(part, unit, from) } if operator?(expression, "/\\")

            found = named(expression, unit, from)
            return steps(found.body, @text.unit(found), [*from, found]) if found

            refuse("it isn't [][\\A id \\in DOMAIN x : …]_x", expression, unit) unless expression.form == :always
            kept = variables(expression.parts.fetch(1), unit, from)
            outer(expression.parts.fetch(0), unit, from, step: true).each do |one|
              refuse("a step that changes only #{one.variable} is let through: write #{one.variable} after the ]_", expression, unit) unless kept.include?(one.variable)
            end
          end

          # Those of x, of <<x, y>>, or of a definition of either.
          def variables(expression, unit, from)
            return [expression.value.to_s] if expression.form == :variable
            return expression.parts.flat_map { |part| variables(part, unit, from) } if expression.form == :tuple

            found = named(expression, unit, from) || refuse("Pinky can't tell which variables are after the ]_", expression, unit)
            variables(found.body, @text.unit(found), [*from, found])
          end

          # The definition without parameters that an expression names, or nil for another expression.
          def named(expression, unit, from)
            return unless expression.form == :call

            found = own(expression, unit)
            refuse("#{found.name} takes parameters", expression, unit) if found.parameters.any?
            refuse("#{found.name} calls itself", expression, unit) if from.any? { |one| one.equal?(found) }
            found
          end

          def outer(expression, unit, from, step: false)
            return expression.parts.flat_map { |part| outer(part, unit, from, step:) } if operator?(expression, "/\\")

            found = named(expression, unit, from)
            return outer(found.body, @text.unit(found), [*from, found], step:) if found

            set = expression.parts.first
            unless expression.form == :all && set && operator?(set, "DOMAIN") && set.parts.fetch(0).form == :variable
              refuse("it isn't \\A id \\in DOMAIN of one variable, about each record by itself", expression, unit)
            end

            variable = set.parts.fetch(0).value.to_s
            each = Each.new(variable:, id: expression.value.to_s, body: expression.parts.fetch(1), unit:)
            fields = @fields[variable] || refuse("the code has no aggregate for #{variable}", set, unit, status: :not_built)
            inner(each.body, unit, Reads.new(what: "#{variable}[#{each.id}]#{" or #{variable}'[#{each.id}]" if step}", variable:, fields:, step:), { each.id => :id }, [], from)
            [each]
          end

          # `names` has what each name stands for: :id, :state, or :value for one that was looked at where it was given. `lets` are the names of the
          # LETs around it.
          def inner(expression, unit, reads, names, lets, from)
            go = ->(one) { inner(one, unit, reads, names, lets, from) }
            case expression.form
            when :parameter
              known = names[expression.value.to_s]
              return if known == :value

              refuse(known == :state ? "it uses #{expression.value} as a whole" : "it uses the id by itself, and not to read the record", expression, unit)
            when :apply then return record(expression, unit, reads, names)
            when :field
              of = expression.parts.fetch(0)
              go.call(of)
              refuse("the code has no field #{expression.value} in #{reads.what}", expression, unit, status: :not_built) if of.form == :apply && !reads.fields.include?(expression.value)
              return
            when :let then return local(expression, unit, reads, names, lets, from)
            when :call then return called(expression, unit, reads, names, lets, from)
            when :operator then refuse("#{expression.value} isn't one of the forms that Pinky compares in a rule", expression, unit) unless OPERATORS.include?(expression.value)
            else refuse("#{form(expression)} isn't one of the forms that Pinky compares in a rule", expression, unit) unless FORMS.include?(expression.form)
            end
            expression.parts.each(&go)
          end

          def record(expression, unit, reads, names)
            of = expression.parts.fetch(0)
            at = expression.parts.fetch(1)
            mine = case of.form
                   when :variable then of.value == reads.variable
                   when :primed then reads.step && of.value == reads.variable
                   else of.form == :parameter && names[of.value.to_s] == :state
                   end
            refuse("it reads something else than #{reads.what}", expression, unit) unless mine && at.form == :parameter && names[at.value.to_s] == :id
          end

          def local(expression, unit, reads, names, lets, from)
            inside = expression.definitions.reduce(lets) do |seen, one|
              inner(one.body, unit, reads, names.merge(one.parameters.to_h { |name| [name, :value] }), seen, from)
              [*seen, one.name]
            end
            expression.parts.each { |part| inner(part, unit, reads, names, inside, from) }
          end

          # A definition sees only what it is given. The id and a state can be given as they are, and anything else is looked at here.
          def called(expression, unit, reads, names, lets, from)
            return expression.parts.each { |part| inner(part, unit, reads, names, lets, from) } if lets.include?(expression.value)

            found = own(expression, unit)
            refuse("#{found.name} calls itself", expression, unit) if from.any? { |one| one.equal?(found) }
            given = found.parameters.zip(expression.parts).to_h do |name, part|
              known = names[part.value.to_s] if part && part.form == :parameter
              next [name, known] if known && known != :value

              inner(part, unit, reads, names, lets, from) if part
              [name, :value]
            end
            inner(found.body, @text.unit(found), reads, given, [], [*from, found])
          end

          # What a name of this module means: its own definition, or one of a module that it EXTENDS.
          def own(expression, unit)
            name = expression.value.to_s
            found = @text.find(unit, name) if @text.shares?(unit, name)
            found || refuse("#{name} is reached through INSTANCE, and names can mean something else there", expression, unit)
          end

          def operator?(expression, name) = expression.form == :operator && expression.value == name

          def form(expression)
            case expression.form
            when :constant then "the constant #{expression.value}, whose value is in the .cfg,"
            when :variable then "#{expression.value} as a whole"
            when :primed then "#{expression.value}', the state after a step,"
            when :all, :exists then "#{expression.form == :all ? "\\A" : "\\E"} inside a rule"
            else expression.form.to_s.tr("_", " ")
            end
          end

          def refuse(what, at, unit, status: :open) = raise(Unlisted.new(what, unit: unit.name, line: at.line, status:))
        end
      end
    end
  end
end
