# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # One way through the code: what must hold of the unknowns for the code to take it, and how it ends. An outcome
      # is Returned, Raised, or the NoTranslation that stopped it. A path may be impossible: that is for the solver.
      Path = Data.define(:unknowns, :conditions, :outcome)
      Returned = Data.define(:value)
      Raised = Data.define(:error)

      # Runs a block of plain Ruby with unknown integers, once for each path through it.
      #
      # Every value of the unknowns belongs to a path. When there are too many paths, each one not followed is still in
      # the list, as a path without a translation.
      class Exploration
        # The largest operation measured in the prototype took 27,317 paths (docs/design/proofs.md, 2.1).
        MAX_PATHS = 40_000
        # On one path. Only a loop that an unknown value controls comes near it.
        MAX_QUESTIONS = 200

        def self.paths(*unknowns, max_paths: MAX_PATHS, max_questions: MAX_QUESTIONS, &code)
          new(unknowns, code, max_paths:, max_questions:).paths
        end

        def initialize(unknowns, code, max_paths:, max_questions:)
          raise ArgumentError, "Two unknowns have the same name: #{unknowns.inspect}" if unknowns.uniq != unknowns

          @unknowns = unknowns
          @code = code
          @max_paths = max_paths
          @max_questions = max_questions
        end

        def paths
          followed = []
          turns = [[]]
          while (turn = turns.pop)
            return followed + [turn, *turns].map { |left| not_followed(left) } if followed.size == @max_paths

            walk = Walk.new(turn, max_questions: @max_questions)
            followed << follow(walk)
            turns.concat(walk.turns_not_taken)
          end
          followed
        end

        private

        def follow(walk)
          outcome = run(walk)
          walk.finish
          path(walk.conditions, walk.failure || outcome)
        end

        def run(walk)
          integers = @unknowns.map { |name| SymbolicInteger.new(Term::Unknown.new(name), walk) }
          Returned.new(watching(walk) { @code.call(*integers) })
        rescue Walk::Stopped
          nil # the walk knows why
        rescue StandardError => e
          Raised.new(e)
        end

        # Tells the walk about two errors as they are raised, because the app's code could rescue them and go on.
        # Some of Ruby's own methods want a real Integer, and raise a TypeError for what stands for one.
        def watching(walk, &)
          TracePoint.new(:raise) do |event|
            error = event.raised_exception
            walk.note_stopped(error) if error.instance_of?(Walk::Stopped)
            next unless error.instance_of?(TypeError)

            walk.note("it raises a TypeError, maybe only for an unknown value (#{error.message})")
          end.enable(&)
        end

        def not_followed(turn)
          reason = "it has more than #{@max_paths} paths"
          path(Walk.conditions(turn), NoTranslation.new(reason:, location: @code.source_location.join(":")))
        end

        def path(conditions, outcome) = Path.new(unknowns: @unknowns, conditions:, outcome:)
      end
    end
  end
end
