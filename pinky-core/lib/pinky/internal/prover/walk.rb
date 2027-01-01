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

        # The same in another thread than the walk's, where the walk can't stop the code. It is an ordinary error there, so
        # that a worker of the app goes on after it.
        class StoppedElsewhere < StandardError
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
        private_constant :KEPT, :OWN_FRAMES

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
          @ended_elsewhere = false
          @thread = Thread.current
          @impure = false
        end

        # Yes or no to a condition. The same question gets the same answer all along a path.
        def yes?(condition)
          kept if finished?
          if failure
            return false unless here? # The walk has failed, so no answer matters, and the code may wait for this thread.

            raise Stopped, failure
          end

          @answers.fetch(condition) { @answers[condition] = answer(condition) }
        end

        def stop(reason, kind: :cannot, next_step: REWRITE, unsteady: false)
          failed = note(reason, kind:, next_step:, unsteady:)
          raise Stopped, failed if here?

          raise StoppedElsewhere, failed
        end

        # Stops for a value of another walk: the code kept it.
        def kept
          @impure = true
          stop(KEPT, next_step: PURE)
        end

        # Settles how this path ends, and lets the code run on until its next question. What another thread does is chance.
        def note(reason, kind: :cannot, next_step: REWRITE, unsteady: false)
          @ended_elsewhere ||= !here? # Also after a failure of its own: the code may wait for that thread.
          @failure ||= NoTranslation.new(reason:, location: app_location, kind:, next_step:, unsteady: unsteady || !here?)
        end

        # Settles how this path ends when it ran for longer than it may, from the thread of its clock (Watch). A real path took
        # at most 0.17 s in four apps, so the stop is steady: only code that never ends, maybe for a value that no real state
        # has, meets it (#175).
        def out_of_time(seconds)
          @ended_elsewhere = true # So that the code is stopped again where it waits, as after a stop of another thread.
          @failure ||= NoTranslation.new(reason: "it ran for more than #{seconds} seconds, maybe only for an unknown value",
                                         next_step: "make it end for every value, also one that no real state has",
                                         location: app_location(@thread.backtrace_locations.to_a))
        end

        # Whether another thread ended this walk, so that the code may be waiting for an answer that never comes.
        def ended_elsewhere? = @ended_elsewhere

        def write(reason, kind: :cannot, next_step: REWRITE)
          @written ||= NoTranslation.new(reason:, location: app_location, kind:, next_step:)
        end

        # The same, for a value that belongs to another walk.
        def note_stopped(stopped)
          @ended_elsewhere ||= !here?
          return if @failure

          @impure = true
          @failure = here? ? stopped.failure : stopped.failure.with(unsteady: true)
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

        def here? = Thread.current.equal?(@thread)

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

        def app_location(frames = caller_locations.to_a)
          frame = frames.find { |location| OWN_FRAMES.none? { |own| location.path.to_s.start_with?(own) } }
          frame ? "#{frame.path}:#{frame.lineno}" : "an unknown place"
        end
      end
    end
  end
end
