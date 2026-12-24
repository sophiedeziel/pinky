# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # One walk through the code, from its start to the end of one path. The code runs again for each path: the walk
      # repeats the answers it was given, then says yes to every new question and notes the "no" for a later walk.
      class Walk
        # Stops the code. An app's `rescue` doesn't catch it, because it isn't a StandardError. Catching it anyway
        # changes nothing: the walk remembers why it stopped.
        class Stopped < Exception
          attr_reader :failure

          def initialize(failure)
            super(failure.message)
            @failure = failure
          end
        end

        CHANGING = "it doesn't do the same thing each time it runs"
        KEPT = "it keeps an unknown value after its path has ended"
        # Frames of the prover itself and of Ruby's own library say nothing about the app's code.
        OWN_FRAMES = [__dir__, "<internal:"].freeze
        private_constant :CHANGING, :KEPT, :OWN_FRAMES

        # Why the walk stopped, or nil.
        attr_reader :failure
        # The answers to give to later walks, one list for each "no" that this walk didn't follow.
        attr_reader :turns_not_taken

        def initialize(given_answers, max_questions:)
          @given_answers = given_answers
          @max_questions = max_questions
          @answers = {}
          @turns_not_taken = []
          @finished = false
        end

        # Yes or no to a condition. The same question gets the same answer all along a path.
        def yes?(condition)
          stop(KEPT) if finished?
          raise Stopped, failure if failure

          @answers.fetch(condition) { @answers[condition] = answer(condition) }
        end

        def stop(reason)
          note(reason)
          raise Stopped, failure
        end

        # Settles how this path ends, and lets the code run on until its next question.
        def note(reason)
          @failure ||= NoTranslation.new(reason:, location: app_location)
        end

        # The same, for a value that belongs to another walk.
        def note_stopped(stopped)
          @failure ||= stopped.failure
        end

        def finish
          @finished = true
          return if failure || @answers.size >= @given_answers.size

          @failure = NoTranslation.new(reason: CHANGING, location: "the end of a path")
        end

        def finished? = @finished

        def conditions = Walk.conditions(@answers)

        def self.conditions(answers)
          answers.map { |condition, answer| answer ? condition : Term.apply(:not, condition) }
        end

        private

        def answer(condition)
          position = @answers.size
          given = @given_answers[position]
          return repeat(condition, given[0], given[1]) if given

          stop("it branches more than #{@max_questions} times on unknown values") if position >= @max_questions
          # escape: Steep reads a list of two things where this is a pair.
          no = [condition, false] #: [term, bool]
          @turns_not_taken << [*@answers.to_a, no]
          true
        end

        def repeat(condition, expected, answer)
          condition == expected ? answer : stop(CHANGING)
        end

        def app_location
          frame = caller_locations.find { |location| OWN_FRAMES.none? { |own| location.path.to_s.start_with?(own) } }
          frame ? "#{frame.path}:#{frame.lineno}" : "an unknown place"
        end
      end
    end
  end
end
