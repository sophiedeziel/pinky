# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # The declared fields of a state or an input, each one standing for any value it may have. Each is one unknown
      # integer: the value of an Integer, the length of a String, or which aggregate a Pinky::Id is of.
      class Unknowns
        # The longest text that is made to play a finding again.
        LONGEST = 100_000

        attr_reader :names

        def initialize(owner, fields)
          @fields = fields
          @names = fields.map { |field| :"#{owner} #{field.name}" }
        end

        # What stands for each field, by name, or nil when these integers aren't values that the fields may have.
        def symbolic(integers)
          return unless @fields.zip(integers).all? { |field, integer| allowed?(field, integer) }

          @fields.zip(integers).to_h do |field, integer|
            [field.name, if field.type == String then Prover::SymbolicText.new(integer)
                         elsif field.type == Id then Prover::SymbolicId.new(integer)
                         else integer
                         end]
          end
        end

        # Real values for what the solver found. The ids are those of a run's aggregates, counted from 1. Any other number
        # is an id that no run makes.
        def plain(model, ids)
          @fields.zip(@names).to_h do |field, name|
            integer = model.fetch(name)
            [field.name, if field.type == String then "a" * integer
                         elsif field.type == Id then id(integer, ids)
                         else integer
                         end]
          end
        end

        # Says that each field has the value it has in `state`.
        def same_as(state, ids)
          terms = @fields.zip(@names).map do |field, name|
            value = state.public_send(field.name)
            integer = if value.is_a?(String) then value.length
                      elsif value.is_a?(Id) then number(value, ids)
                      else value
                      end
            Prover::Term.apply(:"=", Prover::Term::Unknown.new(name), Prover::Term::Constant.new(integer))
          end
          Prover::Term.apply(:and, ALWAYS, *terms)
        end

        # Says that every text is short enough to be made.
        def short
          @fields.zip(@names).select { |field, _| field.type == String }.map do |_, name|
            Prover::Term.apply(:<=, Prover::Term::Unknown.new(name), Prover::Term::Constant.new(LONGEST))
          end
        end

        ALWAYS = Prover::Term.apply(:"=", Prover::Term::Constant.new(0), Prover::Term::Constant.new(0))
        private_constant :ALWAYS

        private

        def allowed?(field, integer)
          return integer >= 0 if field.type == String

          [field.min].compact.all? { |min| integer >= min } && [field.max].compact.all? { |max| integer <= max }
        end

        def id(integer, ids) = integer.between?(1, ids.size) ? ids.fetch(integer - 1) : Internal.id(Aggregate, "no. #{integer}")

        # An id that isn't one of the run's gets a number of its own, below those.
        def number(id, ids)
          index = ids.index(id)
          index ? index + 1 : -id.hash.abs
        end
      end
    end
  end
end
