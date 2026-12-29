# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Walks what no rule's walk covers, only so that a file which that code reads is heard (#244): the check then gives
      # no answer (#229). Nothing else comes of these walks, so what stops one takes nothing away, and what comes after the
      # stop isn't seen (#272). No clock ends them: the paths of a walk and the combinations of a flow are counted.
      #
      # It runs the app's code, so it is called inside Ending.refused, as the proof is.
      class FileWalks
        # How many combinations of its aggregates' statuses, before and after, one rule of a flow is walked with. The ones
        # past that aren't walked (#272).
        MAX_COMBINATIONS = 1_000

        def initialize(solver)
          @solver = solver
        end

        # Its guards, `decide`, `evolve` and computed answers, from each status.
        def operation(operation)
          kind = operation.aggregate
          creates = operation.verb == :creates
          (creates ? [nil] : statuses(kind)).each do |status|
            state = Unknowns.new("state", creates ? [] : kind.fields)
            walk([state, Unknowns.new("input", operation.input.fields)]) do |fields, values|
              before = Proof.state(kind, fields, status) unless creates
              Transition.new(operation).judge(before, operation.input.new(**values))
            end
          end
        end

        # Its `where` and computed answers, from each status.
        def listing(listing)
          kind = listing.aggregate
          where = listing.where
          return if where.nil? && listing.answers.values.compact.empty?

          statuses(kind).each do |status|
            walk([Unknowns.new("state", kind.fields), Unknowns.new("input", listing.input.fields)]) do |fields, values|
              state = Proof.state(kind, fields, status)
              next if where && !where.holds?(*[state, (listing.input.new(**values) if listing.input.fields.any?)].compact)

              Answers.read(listing, state, listing.answers)
            end
          end
        end

        # Each of its `ensures`, with every combination of the statuses that its aggregates can have before and after. The
        # limits of the fields go to the solver: asked by the code, each is a path of its own, and a flow has the fields of
        # all its aggregates twice.
        def flow(flow)
          return if flow.postconditions.empty?

          plan = flow.plan
          kinds = flow.parts.to_h { |part| [part.aggregate_name, part.operation.aggregate] }
          created = flow.parts.select { |part| part.operation.verb == :creates }.map(&:aggregate_name)
          hidden, names = kinds.keys.partition { |name| plan.sights.fetch(name).hidden? }
          sides = names.flat_map { |name| [created.include?(name) ? [nil] : statuses(kinds.fetch(name)), statuses(kinds.fetch(name))] }
          flow.postconditions.each do |rule|
            combinations(sides).each do |statuses|
              states = names.flat_map do |name|
                fields = kinds.fetch(name).fields
                [Limited.new("before_#{name}", created.include?(name) ? [] : fields), Limited.new("after_#{name}", fields)]
              end
              walk([*states, Limited.new("input", plan.input.fields)]) do |*values|
                given = input_of(plan, values.pop)
                before, after = [0, 1].map do |side|
                  names.each_with_index.to_h do |name, at|
                    [name, side == 0 && created.include?(name) ? nil : sight_of(plan, kinds.fetch(name), name, values.fetch(at * 2 + side), statuses.fetch(at * 2 + side))]
                  end
                end
                rule.holds?(Seen.new(before.to_h, hidden, []), Seen.new(after.to_h, hidden, []), given)
              end
            end
          end
        end

        private

        # The first MAX_COMBINATIONS of one value from each list, made as they are asked for.
        def combinations(lists)
          first, *rest = lists
          return [[]] unless first

          rest.reduce(first.map { |one| [one] }.lazy) do |made, list|
            made.flat_map { |some| list.map { |one| [*some, one] } }
          end.first(MAX_COMBINATIONS)
        end

        # One aggregate of a flow, with these fields in this status, as the flow's rules see it.
        def sight_of(plan, kind, name, fields, status) = plan.sights.fetch(name).of(Proof.state(kind, fields, status))

        # The flow's input without its own checks, which the limits that the solver has stand for.
        def input_of(plan, values)
          input = plan.input.allocate
          values.each { |name, value| input.instance_variable_set(:"@#{name}", String === value ? Value.plain(value) : value) }
          input.freeze
        end

        def statuses(kind)
          named = kind.machine&.statuses.to_a
          named.empty? ? [nil] : named
        end

        def walk(unknowns)
          @solver.paths(*unknowns.flat_map(&:names)) do |*integers|
            values = unknowns.map { |one| one.symbolic(integers.shift(one.names.size)) }
            Ending.watched { Current.judging { yield(*values) } } if values.none?(&:nil?)
          end
        end
      end
    end
  end
end
