# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      module Conformance
        # Whether a spec and the code allow the same numbers, for every number, though only some are tried.
        #
        # A set or a condition is read only when it does nothing but compare the number with others that are written out: Int, Nat, a..b,
        # {…}, \cup, \cap, \, \in, <, =, /\, \/, ~ and the like. Between two of those others, the answer can't change. So the numbers beside
        # each of them, and beside each limit of the code, stand for all. Anything else is Unread, and is never taken as agreeing.
        class Limits
          # What Pinky can't compare, and the line.
          class Unread < StandardError
            attr_reader :line

            def initialize(what, line)
              super(what)
              @line = line
            end
          end

          COMPARES = %w[/\\ \\/ ~ < > <= >= = /= \\in \\notin \\cup \\cap \\ ..].freeze
          private_constant :COMPARES

          def initialize(evaluator, text, root)
            @evaluator = evaluator
            @text = text
            @root = root
          end

          # The first number on which a set of the spec and a field of the code differ, with whether the code allows it. Or nil.
          def of_set(set, field)
            differ(field, edges(set, nil)) { |number| group(set).has?(number) }
          rescue Evaluator::Values::Unclear => e
            raise Unread.new(e.message, set.line)
          end

          # The same for the conditions that a call has on the parameter `name`: all of them have to hold.
          def of_conditions(conditions, name, field)
            differ(field, conditions.flat_map { |one| edges(one, name) }) do |number|
              conditions.all? { |one| truth(one, given: { name => number }) }
            end
          end

          # What a set of the spec has, one by one.
          def members(set)
            group(set).list
          rescue Evaluator::Values::Unclear => e
            raise Unread.new(e.message, set.line)
          end

          # The set that an expression comes to.
          def group(expression) = value(expression).then { |found| found.is_a?(Evaluator::Values::Group) ? found : raise(Unread.new("it is no set", expression.line)) }

          def truth(expression, before: {}, given: {})
            found = value(expression, before:, given:)
            found == true || (found == false ? false : raise(Unread.new("it is neither TRUE nor FALSE", expression.line)))
          end

          private

          def value(expression, before: {}, given: {})
            @evaluator.evaluate(expression, before:, given:)
          rescue Evaluator::Unevaluated => e
            raise Unread.new(e.message, e.line)
          end

          def differ(field, edges)
            tried = [0, *edges, field.min, field.max].compact.flat_map { |edge| [edge - 1, edge, edge + 1] }.uniq.sort_by { |number| [number.abs, number] }
            number = tried.find { |one| yield(one) != field.wrong(one).nil? } or return
            [number, field.wrong(number).nil?]
          end

          # The numbers where the answer can change.
          def edges(expression, name)
            return [] if expression.form == :parameter && expression.value == name
            return expression.parts.flat_map { |part| edges(part, name) } if %i[set label].include?(expression.form) || (expression.form == :operator && COMPARES.include?(expression.value))
            return [] if expression.form == :operator && %w[Int Nat].include?(expression.value) # 0 is always tried.
            return edges(called(expression), name) if named_set?(expression)

            found = value(expression) unless about?(expression, name)
            found.is_a?(Integer) ? [found] : raise(Unread.new("Pinky can't compare this for every number", expression.line))
          end

          def about?(expression, name) = (expression.form == :parameter && expression.value == name) || [*expression.parts, *expression.definitions.map(&:body)].any? { |part| about?(part, name) }

          def named_set?(expression) = expression.form == :call && expression.parts.empty? && value(expression).is_a?(Evaluator::Values::Group)
          def called(expression) = (@text.find(@root, expression.value.to_s) || raise(ArgumentError, "no #{expression.value}")).body
        end
      end
    end
  end
end
