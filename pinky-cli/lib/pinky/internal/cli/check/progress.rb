# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # What a check tells while it runs (Unwatched): it shows how far a long one is, on standard error, and adds up what
        # each operation and flow cost.
        class Progress
          # In seconds: a check that ends before the first says nothing.
          FIRST = 3
          EVERY = 10

          # `calls` were made in `searching` seconds, and `paths` followed in `proving` seconds.
          Cost = Data.define(:calls, :searching, :paths, :proving) do
            # @implements Cost

            def seconds = searching + proving
          end
          NOTHING = Cost.new(calls: 0, searching: 0.0, paths: 0, proving: 0.0)
          private_constant :FIRST, :EVERY, :NOTHING

          # By operation or flow.
          attr_reader :costs

          def initialize(planned)
            @names = planned.together.map(&:name).join(", ")
            @bounds = planned.bounds
            @costs = {}
            @next = Unwatched.now + FIRST
            @steps = 0
            @judged = 0
            @said = false
          end

          # The costs are those of the attempt that counts. Who has seen the first one's progress is told that it is over.
          def again
            @costs = {}
            warn "The app's code changed Integer or String during the check, so all of #{@names} is checked again." if @said
          end

          def reached(states, covered)
            say { "Searching #{@names}: #{Levels.grouped(states)} states so far, #{covered} of #{@bounds.steps} steps covered." }
          end

          def called(called, calls, seconds)
            cost = cost(called)
            @costs[called] = cost.with(calls: cost.calls + calls, searching: cost.searching + seconds)
          end

          def proving(steps)
            @steps = steps
            @judged = 0
          end

          def judged(operation, paths, seconds)
            cost = cost(operation)
            @costs[operation] = cost.with(paths: cost.paths + paths, proving: cost.proving + seconds)
            @judged += 1
            say { "Proving #{@names}: #{@judged} of #{@steps} steps, each an operation against a rule." }
          end

          def leveling = say { "Looking for checks that check nothing in #{@names}." }

          private

          def cost(called) = @costs.fetch(called, NOTHING)

          def say
            now = Unwatched.now
            return if now < @next

            @next = now + EVERY
            @said = true
            warn yield
          end
        end
      end
    end
  end
end
