# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # Which texts need only one value, in a spec with half of a flow, where every value is tried with every other. That is so when every
        # use of the text is of a form in `follow` or `operator` that only stores it or hands it on. In any other form, also one that nobody
        # thought of, something may ask about it. A text is followed by the names that it gets, whichever module they are in: that finds too
        # many uses, and never too few.
        class Texts
          # Where a text goes when something asks about it. No name of TLA+ is like this.
          ASKED = ["?"].freeze
          # A form that says only whether something holds, or that drops the text.
          NOWHERE = Array.new.freeze
          private_constant :ASKED, :NOWHERE

          # `spec` is the one that is written, with those that it uses, and `modules` are those of the app.
          def initialize(spec, modules)
            units = spec.modules.values
            @definitions = units.flat_map(&:definitions)
            @called = @definitions.flat_map { |one| [one, *to_enum(:each_part, one.body).flat_map(&:definitions)] }.group_by(&:name)
            @goes = Hash.new { |all, name| all[name] = [] }
            # The fields that the code of a guard or a rule reads. A parameter for one of them can be called name__2 in the spec.
            @read = []
            # Requirements that are there and that the spec doesn't use yet can ask about anything.
            @sure = spec.left_out.empty?
            units.flat_map(&:instances).each { |one| one.with.each { |name, value| connect(name, value) } }
            units.flat_map(&:assumptions).each { |one| follow(one.body, NOWHERE) }
            @definitions.each { |one| follow(one.body, [one.name]) }
            read_by_code(modules.flat_map { |mod| Connection.classes(mod) })
          end

          # Whether nothing in the spec or in the code of a guard asks anything of this constant's texts.
          def unread?(name) = @sure && reached(name).none? { |one| ASKED.include?(one) || @read.include?(one.sub(/__\d+\z/, "")) }

          private

          def reached(name)
            found = [name]
            found.each { |one| found.concat(@goes.fetch(one, []) - found) }
            found
          end

          def each_part(expression, &)
            yield expression
            expression.parts.each { |part| each_part(part, &) }
            expression.definitions.each { |one| each_part(one.body, &) }
          end

          def goes(name, to) = @goes[name.to_s.split("!").last.to_s] |= to

          # The two names of one variable: what is asked of the one is asked of the other.
          def connect(name, value)
            follow(value, [name])
            goes(name, [value.value.to_s]) if value.form == :variable
          end

          # Where the value of this expression goes. These are the forms that ask nothing of a text in them.
          def follow(expression, to)
            parts = expression.parts
            case expression.form
            when :number, :text then nil
            when :constant, :variable, :primed, :parameter then goes(expression.value, to)
            when :call then call(expression, to)
            when :operator then operator(expression, to)
            when :let
              expression.definitions.each { |one| follow(one.body, [one.name]) }
              follow(parts.fetch(0), to)
            when :exists, :all
              follow(parts.fetch(0), [expression.value.to_s])
              follow(parts.fetch(1), NOWHERE)
            when :if
              follow(parts.fetch(0), NOWHERE)
              parts.drop(1).each { |part| follow(part, to) }
            when :label, :unchanged then parts.each { |part| follow(part, NOWHERE) }
            when :set, :tuple then parts.each { |part| follow(part, to) }
            when :record, :record_set then Array(expression.value).zip(parts).each { |field, part| follow(part, [field.to_s, *to]) if part }
            when :field
              goes(expression.value, to)
              follow(parts.fetch(0), NOWHERE)
            when :apply, :functions
              of, key = expression.form == :apply ? parts : parts.reverse
              follow(of, to) if of
              follow(key, ASKED) if key
            when :except
              follow(parts.fetch(0), to)
              parts.drop(1).each { |change| change(change, to) }
            else asked(expression)
            end
          end

          # Anything else asks. What was there before a change is an @, which has no name to follow.
          def asked(expression)
            @sure = false if expression.form == :at
            expression.parts.each { |part| follow(part, ASKED) }
          end

          def change(change, to)
            value, *path = change.parts
            fields, keys = path.partition { |one| one.form == :text }
            follow(value, [*fields.map { |one| one.value.to_s }, *to]) if value
            keys.each { |key| follow(key, ASKED) }
          end

          # What a definition is given goes to its parameters, and what it makes of that has its name.
          def call(expression, to)
            goes(expression.value, to)
            found = @called[expression.value.to_s.split("!").last.to_s] or return asked(expression)
            found.each { |one| expression.parts.each_with_index { |part, at| follow(part, one.parameters[at] ? [one.parameters.fetch(at)] : ASKED) } }
          end

          def operator(expression, to)
            one, other = expression.parts
            case expression.value
            when "/\\", "\\/", "~", "=>", "DOMAIN" then expression.parts.each { |part| follow(part, NOWHERE) }
            when "@@", "\\cup" then expression.parts.each { |part| follow(part, to) }
            when ":>"
              follow(one, ASKED) if one
              follow(other, to) if other
            when "NotFollowed" then follow(other, to) if other
            when "=" then same(expression)
            when "\\in", "\\subseteq" then within(expression)
            else asked(expression)
            end
          end

          # x' = … stores, and x = <<>> says that no record is there yet.
          def same(expression)
            one, other = expression.parts
            return asked(expression) unless one && other
            return follow(other, [one.value.to_s]) if one.form == :primed

            asked(expression) unless one.form == :variable && other.form == :tuple && other.parts.empty?
          end

          # Every text is in STRING, and in a set of records with STRING for its field.
          def within(expression)
            one, set = expression.parts
            set = @called[set.value.to_s.split("!").last.to_s]&.first&.body || set if set && set.form == :call && set.parts.empty?
            return asked(expression) unless one && set && (set.form == :record_set || set.value == "STRING")

            follow(one, NOWHERE)
            Array(set.value).zip(set.parts).each { |field, values| goes(field, ASKED) unless values&.value == "STRING" } if set.form == :record_set
          end

          # Two modules can have one of the same name, and then the code of both counts.
          # A guard or a rule that isn't written in the spec is a NotFollowed there. A person will write it, so what its code may read counts too.
          # No spec that uses another one checks an …_ensures.
          def read_by_code(classes)
            open = @definitions.reject { |one| one.name.end_with?("_ensures") }.select { |one| to_enum(:each_part, one.body).any? { |part| part.value == "NotFollowed" } }.map(&:name)
            told = classes.flat_map do |one|
              name = Names.short(one)
              if one < Pinky::Operation then operation(one, open.select { |found| found.match?(/(?:\A|_)#{name}(?:\z|_(?:allowed|any_\w+))/) })
              elsif one < Pinky::Aggregate then rules(one, open.select { |found| found.match?(/(?:\A|_)#{name}_(?:\d+|rules)\z/) })
              else []
              end
            end
            @sure = false if (open - told).any?
          end

          # What its decide and its evolve read isn't in one block, so there it is every field.
          def operation(operation, found)
            return found if found.empty?

            kinds = operation.verb == :creates ? [operation.input] : [operation.aggregate, operation.input]
            operation.guards.each { |guard| note(Block.reads(guard.condition, kinds)) }
            note(kinds.map { |kind| kind.fields.map(&:name) }) if found.any? { |name| name.include?("_any_") }
            found
          end

          def rules(aggregate, found)
            return found if found.empty?

            aggregate.invariants.each { |rule| note(Block.reads(rule.condition, [aggregate])) }
            found
          end

          def note(fields)
            fields ? @read |= fields.flatten.map(&:to_s) : @sure = false
          end
        end
      end
    end
  end
end
