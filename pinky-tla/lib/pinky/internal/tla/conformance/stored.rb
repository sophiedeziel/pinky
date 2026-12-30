# frozen_string_literal: true

require "pinky/internal/proof"

module Pinky
  module Internal
    module TLA
      module Conformance
        # The state that an operation leaves on one path, as plain data: how each value was computed from the unknowns. It can be made again in
        # another walk over the same unknowns, so what is asked of it doesn't run the operation again.
        #
        # What isn't listed here can't be made again, and is Unkept: a value that isn't what the operation left would give a wrong answer.
        class Stored < Data.define(:kind, :fields, :status)
          class Unkept < StandardError; end

          # Asked of the object itself, since what stands for a value answers as the value does.
          READ = Kernel.instance_method(:instance_variable_get)
          CLASS = Kernel.instance_method(:class)
          private_constant :READ, :CLASS

          class << self
            # `known` has the unknowns of the walk that led to `state`, by name. Raises Unkept. Called after the walk.
            def of(state, known)
              kind = state.class
              walk = known.each_value.first&.then { |one| read(one, :@walk) }
              # escape: what a field holds, whatever the app's own reader says.
              fields = kind.fields.to_h { |field| [field.name, keep(state.instance_variable_get(:"@#{field.name}"), walk)] }
              machine = kind.machine
              new(kind:, fields:, status: (state.instance_variable_get(:"@#{machine.name}") if machine))
            end

            private

            def read(value, name) = READ.bind_call(value, name)

            def keep(value, walk)
              type = CLASS.bind_call(value)
              return [:real, value] if [Integer, String, Id].include?(type)

              # The app kept it from another path, where it stood for another value.
              raise Unkept, "it stores an unknown value of another path" if [Prover::SymbolicInteger, Prover::SymbolicText, Prover::StrippedText, Prover::SymbolicId].include?(type) && !read(value, :@walk).equal?(walk)

              if type == Prover::SymbolicInteger then read(value, :@term).then { |term| check(term) && [:integer, term] }
              elsif type == Prover::SymbolicText then [:text, keep(read(value, :@length), walk), keep(read(value, :@characters), walk)]
              elsif type == Prover::StrippedText then [:stripped, keep(read(value, :@length), walk), keep(read(value, :@characters), walk)]
              elsif type == Prover::SymbolicId then [:id, keep(read(value, :@number), walk)]
              else raise Unkept, "it stores a value that Pinky can't make again"
              end
            end

            # Whether `compute` gives this term again.
            def check(term)
              return true unless term.is_a?(Prover::Term::Application)

              by = term.arguments.last
              known = case term.function
                      when :+, :-, :* then true
                      # By a number above 0, Ruby and SMT-LIB2 divide alike, and Ruby asks nothing.
                      when :div, :mod then by.is_a?(Prover::Term::Constant) && by.value.positive?
                      end
              raise Unkept, "it stores a number computed with #{term.function}, in a way that Pinky can't work out again" unless known

              term.arguments.all? { |one| check(one) }
            end
          end

          # The state again, with the unknowns of another walk. Called during that walk.
          def again(known) = Proof.state(kind, fields.transform_values { |kept| value(kept, known) }, status)

          private

          def value(kept, known)
            form, one, two = kept
            case form
            when :integer then compute(one, known)
            when :text then Prover::SymbolicText.new(value(one, known), value(two, known))
            when :stripped then Prover::SymbolicText.new(value(one, known), value(two, known)).strip
            when :id then Prover::SymbolicId.new(value(one, known))
            else one
            end
          end

          def compute(term, known)
            case term
            when Prover::Term::Unknown then known.fetch(term.name)
            when Prover::Term::Constant then term.value
            else
              one, two = term.arguments.map { |argument| compute(argument, known) }
              case term.function
              when :+ then one + two
              when :- then two ? one - two : -one
              when :* then one * two
              when :div then one / two
              else one % two
              end
            end
          end
        end
      end
    end
  end
end
