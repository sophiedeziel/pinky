# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # The declared fields of a state or an input, each one standing for any value it may have. Each is one unknown
      # integer: the value of an Integer, the length of a String, or which aggregate a Pinky::Id is of.
      class Unknowns
        # The longest text that is made to play a finding again.
        LONGEST = 100_000

        def initialize(owner, fields)
          @fields = fields
          @named = fields.to_h { |field| [:"#{owner} #{field.name}", field] }
        end

        def names = @named.keys

        # What stands for each field, by name, or nil when these integers aren't values that the fields may have.
        def symbolic(integers)
          return unless @fields.each_with_index.all? { |field, at| allowed?(field, integers.fetch(at)) }

          @fields.each_with_index.to_h do |field, at|
            integer = integers.fetch(at)
            [field.name, if field.type == String then Prover::SymbolicText.new(integer)
                         elsif field.type == Id then Prover::SymbolicId.new(integer)
                         else integer
                         end]
          end
        end

        # Real values for what the solver found. A number from 1 is the place of an id in `ids`. Any other
        # number is an id that no run makes.
        def plain(model, ids)
          @named.to_h do |name, field|
            integer = model.fetch(name)
            [field.name, if field.type == String then "a" * integer
                         elsif field.type == Id then id(integer, ids)
                         else integer
                         end]
          end
        end

        # Says that the unknowns are those of `state`, whose ids are all in `ids`.
        def same_as(state, ids)
          terms = integers(state, ids).map do |name, integer|
            Prover::Term.apply(:"=", Prover::Term::Unknown.new(name), Prover::Term::Constant.new(integer))
          end
          Prover::Term.apply(:and, ALWAYS, *terms)
        end

        # Whether the unknowns of the model are those of `state`. The characters of a text don't matter: no path asks.
        def in?(model, state, ids) = integers(state, ids).all? { |name, integer| model[name] == integer }

        # Says that every text is short enough to be made.
        def short
          @named.select { |_, field| field.type == String }.keys.map do |name|
            Prover::Term.apply(:<=, Prover::Term::Unknown.new(name), Prover::Term::Constant.new(LONGEST))
          end
        end

        ALWAYS = Prover::Term.apply(:"=", Prover::Term::Constant.new(0), Prover::Term::Constant.new(0))
        private_constant :ALWAYS

        private

        # What `state` has for each unknown.
        def integers(state, ids)
          @named.transform_values do |field|
            value = state.instance_variable_get(:"@#{field.name}") # what the field holds, whatever the app's own reader says
            if value.is_a?(String) then value.length
            elsif value.is_a?(Id) then ids.index(value).to_i + 1
            else value
            end
          end
        end

        def allowed?(field, integer)
          return integer >= 0 if field.type == String

          [field.min].compact.all? { |min| integer >= min } && [field.max].compact.all? { |max| integer <= max }
        end

        def id(integer, ids) = integer.between?(1, ids.size) ? ids.fetch(integer - 1) : Internal.id(Aggregate, "no. #{integer}")
      end
    end
  end
end
