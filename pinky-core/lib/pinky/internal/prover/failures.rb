# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      ACCEPT = "accept the lower level beside the rule, with accept: :searched and because: \"your reason\""

      # The two reasons the prover can't follow. They are reported apart, because their remedies differ (RFC 0007).

      # The Ruby has no translation the solver understands.
      NoTranslation = Data.define(:reason, :location) do
        # @implements NoTranslation

        def message = <<~TEXT.chomp
          The prover can't follow this code: #{reason}, at #{location}.
          Next: change the code so that the prover can follow it, or #{ACCEPT}.
        TEXT
      end

      # The question was translated, and the solver has no answer.
      Unsettled = Data.define(:reason) do
        # @implements Unsettled

        def message = <<~TEXT.chomp
          The solver can't settle the question: #{reason}.
          Next: simplify the arithmetic (multiplying two unknown amounts is the usual cause), or #{ACCEPT}.
        TEXT
      end

      # There is no solver to ask.
      class SolverMissing < StandardError
        def initialize(command)
          super(<<~TEXT.chomp)
            Z3 can't be started: there is no program called #{command.inspect}.
            Next: install Z3 ("brew install z3" or "apt-get install z3"), then try again.
          TEXT
        end
      end

      # Z3 stopped, or answered something that Pinky doesn't understand.
      class SolverFault < StandardError
        def initialize(answer)
          super(<<~TEXT.chomp)
            Z3 gave no usable answer: #{answer}.
            Next: run "z3 --version" to check that Z3 works. If it does, this is a fault in Pinky: please report it.
          TEXT
        end
      end
    end
  end
end
