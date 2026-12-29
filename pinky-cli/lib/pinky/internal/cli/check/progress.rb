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
          # More calls than this from one state are said before the search makes them. In the apps measured for #232, a search
          # that finishes makes 7,200 at most, and the one that doesn't makes 250,000,000. A list of 78,125 took 31 MB, and one
          # of 1,953,125 took 2.3 GB.
          MANY = 100_000

          # `calls` were made in `searching` seconds, and `paths` followed in `proving` seconds.
          Cost = Data.define(:calls, :searching, :paths, :proving) do
            # @implements Cost

            def seconds = searching + proving
          end
          NOTHING = Cost.new(calls: 0, searching: 0.0, paths: 0, proving: 0.0)
          private_constant :FIRST, :EVERY, :MANY, :NOTHING

          # By operation or flow.
          attr_reader :costs

          # `others` are the modules that aren't in this search, and that can be checked without it.
          def initialize(planned, others = [])
            @others = others
            @many = Set[]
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

          # At once, and not only every few seconds: what follows can take all the memory there is.
          def trying(called, calls)
            return if calls <= MANY || !@many.add?(called)

            other = @others.first
            warn "#{called} can be called in #{Levels.grouped(calls)} ways from one state, with the values that the search tries for each " \
                 "input, and the search makes them all. This can take very long, and a lot of memory.\n" \
                 "Next: press Ctrl-C to stop it#{", then check another module by its name, such as pnk check #{other.name}" if other}."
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
