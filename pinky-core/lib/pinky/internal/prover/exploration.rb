# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # One way through the code: what must hold of the unknowns for the code to take it, and how it ends. An outcome
      # is Returned, Raised, or the NoTranslation that stopped it. A path may be impossible: that is for the solver.
      Path = Data.define(:unknowns, :conditions, :outcome)
      Returned = Data.define(:value)
      # `written` is a NoTranslation when an unknown value was put into words on the way, or nil. The error may then not be
      # the one that real values give.
      Raised = Data.define(:error, :written)

      # Runs a block of plain Ruby with unknown integers, once for each path through it.
      #
      # Every value of the unknowns belongs to a path. When there are too many paths, each one not followed is still in
      # the list, as a path without a translation.
      class Exploration
        # The largest operation measured in the prototype took 27,317 paths (docs/design/proofs.md, 2.1).
        MAX_PATHS = 40_000
        # On one path. Only a loop that an unknown value controls comes near it.
        MAX_QUESTIONS = 200

        # Why no code can be followed as Ruby stands now, or nil. It is asked before a walk, and by the proof after all of
        # them, since a walk can load a file (#198).
        #
        # It goes through the objects that Ruby holds, and one that nothing refers to any more does no harm: a Method, a
        # refinement or a proc that the app is done with. Ruby takes it away at a time of its own, and the level would change
        # with that (#223). So what is found counts only when it is still there once Ruby has collected. A method that the app
        # redefined, or a `method_added` that hides a change, is there for good, so it is the answer at once.
        def self.refusal
          changed = RubysOwn.changed
          return changed if changed && changed.location != RubysOwn::REFINEMENT

          hidden = Watch.hidden_change
          return hidden if hidden
          return unless changed || Watch.hidden_lookup

          GC.start
          # All of it again: a finalizer of the app has run since, and can have left any of these.
          Watch.hidden_change || RubysOwn.changed || Watch.hidden_lookup
        end

        def self.paths(*unknowns, max_paths: MAX_PATHS, max_questions: MAX_QUESTIONS, looked: false, &code)
          new(unknowns, code, max_paths:, max_questions:, looked:).paths
        end

        def initialize(unknowns, code, max_paths:, max_questions:, looked: false)
          raise ArgumentError, "Two unknowns have the same name: #{unknowns.inspect}" if unknowns.uniq != unknowns

          @unknowns = unknowns
          @code = code
          @max_paths = max_paths
          @max_questions = max_questions
          @looked = looked
          @watch = Watch.new
        end

        def paths
          refused = Exploration.refusal unless @looked
          return [path([], refused)] if refused

          @watch.open { follow_all }
        end

        private

        def follow_all
          hooked = @watch.hooked
          return [path([], hooked)] if hooked

          # escape: an empty list doesn't say what it will hold.
          followed = [] #: Array[Path]
          # escape: as for followed.
          turns = [[]] #: Array[answers]
          while (turn = turns.pop)
            return followed + [turn, *turns].map { |left| not_followed(left) } if followed.size == @max_paths

            walk = Walk.new(turn, max_questions: @max_questions)
            followed << follow(walk)
            turns.concat(walk.turns_not_taken)
          end
          followed
        end

        def follow(walk)
          outcome = run(walk)
          walk.finish
          path(walk.conditions, walk.failure || (outcome.is_a?(Raised) ? outcome : walk.written) || outcome)
        end

        # What another thread raises, such as a time limit around the check, waits for the end of the walk. In the middle of
        # one, it would pass for an error of the code. A signal, such as Ctrl-C, doesn't wait, nor does the walk's own clock
        # (Watch, #175).
        def run(walk)
          Thread.handle_interrupt(SignalException => :immediate, Walk::Stopped => :immediate, Object => :never) { outcome_of(walk) }
        end

        def outcome_of(walk)
          integers = @unknowns.map { |name| SymbolicInteger.new(Term::Unknown.new(name), walk) }
          Returned.new(@watch.over(walk) { @code.call(*integers) })
        rescue Walk::Stopped => e
          e.failure
        rescue SystemStackError
          # Ruby may go round in circles only because the value isn't a real one, and it doesn't tell Watch.
          NoTranslation.new(reason: "it calls itself too many times, maybe only for an unknown value", location: "an unknown place")
        rescue SignalException, NoMemoryError
          raise # From the person or the machine, not from the code.
        rescue Exception => e # Also a Pinky::Violation, and an `exit`, which must not end the check.
          Raised.new(e, walk.written)
        end

        def not_followed(turn)
          reason = "it has more than #{@max_paths} paths"
          path(Walk.conditions(turn),
               NoTranslation.new(reason:, next_step: "ask fewer questions of unknown values, or split the operation",
                                 location: @code.source_location&.join(":") || "a block with no source"))
        end

        def path(conditions, outcome) = Path.new(unknowns: @unknowns, conditions:, outcome:)
      end
    end
  end
end
