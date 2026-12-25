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
        # Frames of Pinky itself and of Ruby's own library say nothing about the app's code.
        OWN_FRAMES = ["#{File.expand_path("../..", __dir__)}/", "<internal:"].freeze
        PURE = "make it give the same answer for the same values, and keep nothing between calls"
        private_constant :CHANGING, :KEPT, :OWN_FRAMES, :PURE

        # Why the walk stopped, or nil.
        attr_reader :failure
        # Why nothing can be concluded from this path if it ends well: the code put an unknown value into words. An error
        # message that names the value is the usual case, so the code goes on, and an error stays an error.
        attr_reader :written
        # The answers to give to later walks, one list for each "no" that this walk didn't follow.
        attr_reader :turns_not_taken

        def initialize(given_answers, max_questions:)
          @given_answers = given_answers
          @max_questions = max_questions
          @answers = {}
          @turns_not_taken = []
          @finished = false
          @impure = false
        end

        # Yes or no to a condition. The same question gets the same answer all along a path.
        def yes?(condition)
          kept if finished?
          raise Stopped, failure if failure

          @answers.fetch(condition) { @answers[condition] = answer(condition) }
        end

        def stop(reason, kind: :cannot, next_step: REWRITE)
          note(reason, kind:, next_step:)
          raise Stopped, failure
        end

        # Stops for a value of another walk: the code kept it.
        def kept
          @impure = true
          stop(KEPT, next_step: PURE)
        end

        # Settles how this path ends, and lets the code run on until its next question.
        def note(reason, kind: :cannot, next_step: REWRITE)
          @failure ||= NoTranslation.new(reason:, location: app_location, kind:, next_step:)
        end

        def write(reason, kind: :cannot, next_step: REWRITE)
          @written ||= NoTranslation.new(reason:, location: app_location, kind:, next_step:)
        end

        # The same, for a value that belongs to another walk.
        def note_stopped(stopped)
          return if @failure

          @impure = true
          @failure = stopped.failure
        end

        def finish
          @finished = true
          return if failure || @answers.size >= @given_answers.size

          @impure = true
          @failure = NoTranslation.new(reason: CHANGING, next_step: PURE, location: "the end of a path")
        end

        def finished? = @finished

        # What must hold of the unknowns to take this path. When the code isn't pure, the answers say nothing about the next
        # time it runs, so the path may happen whatever the values.
        def conditions = @impure ? [] : Walk.conditions(@answers)

        def self.conditions(answers)
          answers.map { |condition, answer| answer ? condition : Term.apply(:not, condition) }
        end

        private

        def answer(condition)
          position = @answers.size
          given = @given_answers[position]
          return repeat(condition, given[0], given[1]) if given

          if position >= @max_questions
            stop("it branches more than #{@max_questions} times on unknown values",
                 next_step: "write it without a loop that an unknown value controls")
          end
          # escape: Steep reads a list of two things where this is a pair.
          no = [condition, false] #: [term, bool]
          @turns_not_taken << [*@answers.to_a, no]
          true
        end

        def repeat(condition, expected, answer)
          return answer if condition == expected

          @impure = true
          stop(CHANGING, next_step: PURE)
        end

        def app_location
          frame = caller_locations.find { |location| OWN_FRAMES.none? { |own| location.path.to_s.start_with?(own) } }
          frame ? "#{frame.path}:#{frame.lineno}" : "an unknown place"
        end
      end
    end
  end
end
