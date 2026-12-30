# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      module Conformance
        # The rules about a state that Pinky compares: \A id \in DOMAIN x : P, or several of them joined by /\, or named by another definition.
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

          private

          def outer(expression, unit, from)
            return expression.parts.flat_map { |part| outer(part, unit, from) } if operator?(expression, "/\\")

            if expression.form == :call
              found = own(expression, unit)
              refuse("#{found.name} takes parameters", expression, unit) if found.parameters.any?
              refuse("#{found.name} calls itself", expression, unit) if from.any? { |one| one.equal?(found) }
              return outer(found.body, @text.unit(found), [*from, found])
            end
            set = expression.parts.first
            unless expression.form == :all && set && operator?(set, "DOMAIN") && set.parts.fetch(0).form == :variable
              refuse("it isn't \\A id \\in DOMAIN of one variable, about each record by itself", expression, unit)
            end

            variable = set.parts.fetch(0).value.to_s
            each = Each.new(variable:, id: expression.value.to_s, body: expression.parts.fetch(1), unit:)
            refuse("the code has no aggregate for #{variable}", set, unit, status: :not_built) unless @fields[variable]
            inner(each.body, unit, each, { each.id => :id }, [], from)
            [each]
          end

          # `names` has what each name stands for: :id, or :value for one that was looked at where it was given. `lets` are the names of the
          # LETs around it.
          def inner(expression, unit, each, names, lets, from)
            go = ->(one) { inner(one, unit, each, names, lets, from) }
            case expression.form
            when :parameter
              return if names[expression.value.to_s] == :value

              refuse("it uses the id by itself, and not to read the record", expression, unit)
            when :apply then return record(expression, unit, each, names)
            when :field
              of = expression.parts.fetch(0)
              go.call(of)
              known = @fields.fetch(each.variable).to_a
              refuse("the code has no field #{expression.value} in #{each.variable}", expression, unit, status: :not_built) if of.form == :apply && !known.include?(expression.value)
              return
            when :let then return local(expression, unit, each, names, lets, from)
            when :call then return called(expression, unit, each, names, lets, from)
            when :operator then refuse("#{expression.value} isn't one of the forms that Pinky compares in a rule", expression, unit) unless OPERATORS.include?(expression.value)
            else refuse("#{form(expression)} isn't one of the forms that Pinky compares in a rule", expression, unit) unless FORMS.include?(expression.form)
            end
            expression.parts.each(&go)
          end

          def record(expression, unit, each, names)
            of = expression.parts.fetch(0)
            at = expression.parts.fetch(1)
            mine = of.form == :variable && of.value == each.variable && at.form == :parameter && names[at.value.to_s] == :id
            refuse("it reads something else than #{each.variable}[#{each.id}]", expression, unit) unless mine
          end

          def local(expression, unit, each, names, lets, from)
            inside = expression.definitions.reduce(lets) do |seen, one|
              inner(one.body, unit, each, names.merge(one.parameters.to_h { |name| [name, :value] }), seen, from)
              [*seen, one.name]
            end
            expression.parts.each { |part| inner(part, unit, each, names, inside, from) }
          end

          # A definition sees only what it is given. The id can be given as it is, and anything else is looked at here.
          def called(expression, unit, each, names, lets, from)
            return expression.parts.each { |part| inner(part, unit, each, names, lets, from) } if lets.include?(expression.value)

            found = own(expression, unit)
            refuse("#{found.name} calls itself", expression, unit) if from.any? { |one| one.equal?(found) }
            given = found.parameters.zip(expression.parts).to_h do |name, part|
              next [name, :id] if part && part.form == :parameter && names[part.value.to_s] == :id

              inner(part, unit, each, names, lets, from) if part
              [name, :value]
            end
            inner(found.body, @text.unit(found), each, given, [], [*from, found])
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
