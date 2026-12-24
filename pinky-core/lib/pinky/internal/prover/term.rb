# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # What the prover knows of a value: how it was computed. A term is written in SMT-LIB2, the solver's language.
      module Term
        Unknown = Data.define(:name) do
          # @implements Unknown

          # The prefix keeps an unknown called `mod` apart from SMT-LIB2's own `mod`.
          def to_smt = "|unknown #{name}|"
        end

        Constant = Data.define(:value) do
          # @implements Constant

          def to_smt = value.negative? ? "(- #{value.abs})" : value.to_s
        end

        # An SMT-LIB2 function and what it is applied to.
        Application = Data.define(:function, :arguments) do
          # @implements Application

          def to_smt = "(#{function} #{arguments.map(&:to_smt).join(" ")})"
        end

        def self.apply(function, *arguments) = Application.new(function, arguments)
      end
    end
  end
end
