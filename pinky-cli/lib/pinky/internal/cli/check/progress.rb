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
          # More calls than this from one state are said before the search makes them. With the default `inputs:`, it takes
          # more than 10 aggregates of a kind; an app that raises `inputs:` can get there with one.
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
          end

          def reached(states, covered)
            say { "Searching #{@names}: #{Levels.grouped(states)} states so far, #{covered} of #{@bounds.steps} steps covered." }
          end

          # At once, and not only every few seconds: all these calls are made before the next state is reached.
          # The bound to lower is `per_kind:` when only the number of aggregates makes the calls so many.
          def trying(called, calls, inputs)
            return if calls <= MANY || !@many.add?(called)

            bound = inputs > [@bounds.inputs, MANY].min ? :inputs : :per_kind
            other = @others.first
            warn "The search makes #{Levels.grouped(calls)} calls of #{called} from one state, with #{bound}: #{Levels.grouped(@bounds.public_send(bound))}. " \
                 "This can take very long.\n" \
                 "Next: press Ctrl-C to stop it, and lower #{bound}: in pinky.yml#{", or check another module by its name, such as pnk check #{other.name}" if other}."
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
            warn yield
          end
        end
      end
    end
  end
end
