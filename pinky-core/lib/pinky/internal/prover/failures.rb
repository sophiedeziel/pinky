# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      ACCEPT = "accept the lower level beside the rule, with accept: :searched and because: \"your reason\""

      REWRITE = "change the code so that the prover can follow it"

      # The two reasons the prover can't follow. They are reported apart, because their remedies differ (RFC 0007).

      # The Ruby has no translation the solver understands. `kind` says which remedy fits: `:not_yet`, for a method that
      # a later version could translate, or `:cannot`, for code that has to be written in another way. `unsteady` says that a
      # clock or another thread stopped the walk, so that the same code may be followed on another run.
      NoTranslation = Data.define(:kind, :reason, :next_step, :location, :unsteady) do
        # @implements NoTranslation

        def initialize(reason:, location:, kind: :cannot, next_step: REWRITE, unsteady: false) = super

        # No accept: for one that another run may follow, since no contract is written then, whatever the app accepts.
        def message = <<~TEXT.chomp
          The prover can't follow this code: #{reason}, at #{location}.
          Next: #{next_step}#{", or #{ACCEPT}" unless unsteady}#{", until it is translated" if kind == :not_yet}.
        TEXT
      end

      SIMPLIFY = "simplify the arithmetic (multiplying two unknown amounts is the usual cause), or #{ACCEPT}"

      # The question was translated, and the solver has no answer.
      Unsettled = Data.define(:reason, :next_step) do
        # @implements Unsettled

        def initialize(reason:, next_step: SIMPLIFY) = super

        def message = <<~TEXT.chomp
          The solver can't settle the question: #{reason}.
          Next: #{next_step}.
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
