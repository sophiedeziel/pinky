# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Walks what no rule's walk covers, only so that a file which that code reads is heard (#244): the check then gives
      # no answer (#229). What stops one of these walks takes nothing away, and what comes after the stop isn't seen
      # (#272). Only the limit on the paths of one walk does (`past`): it is a count, and no clock ends them.
      #
      # Whether any code can be followed (Exploration.refusal) is asked once, by who makes these walks, and not before each:
      # that look was half their time, and a check whose answer to it changes has none in the end (#198).
      #
      # It runs the app's code, so it is called inside Ending.refused, as the proof is.
      class FileWalks
        # What stands for "it didn't exist" among the statuses: no machine's status is a text.
        ABSENT = "absent"
        private_constant :ABSENT

        # What an aggregate of a flow looks like before or after it, made when a rule first asks for it, for FlowRun::Seen.
        class Side
          def initialize(names, &make)
            @names = names
            @make = make
            @made = {}
          end

          def key?(name) = @names.include?(name)
          def keys = @names

          def fetch(name)
            @made.fetch(name) { @made[name] = @make.call(name) }
          end
        end

        # What has more paths than one walk follows, or nil.
        attr_reader :past

        def initialize(solver)
          @solver = solver
          @past = nil
        end

        # Its guards, `decide`, `evolve` and computed answers, from each status.
        def operation(operation)
          kind = operation.aggregate
          creates = operation.verb == :creates
          (creates ? [nil] : statuses(kind)).each do |status|
            state = Unknowns.new("state", creates ? [] : kind.fields)
            walk(operation.to_s, [state, Unknowns.new("input", operation.input.fields)]) do |(fields, values)|
              before = Proof.state(kind, fields, status) unless creates
              Transition.new(operation).judge(before, operation.input.new(**values))
            end
          end
        end

        # Its `where` and computed answers, from each status.
        def listing(listing)
          kind = listing.aggregate
          where = listing.where
          statuses(kind).each do |status|
            walk(listing.to_s, [Unknowns.new("state", kind.fields), Unknowns.new("input", listing.input.fields)]) do |(fields, values)|
              state = Proof.state(kind, fields, status)
              # A call builds its input whether or not anything asks for it, and the class may be the app's own.
              input = listing.input.new(**values)
              next if where && !where.holds?(*[state, (input if listing.input.fields.any?)].compact)

              Answers.read(listing, state, listing.answers)
            end
          end
        end

        # Each of its `ensures`, in one walk. Which status an aggregate has, before and after, is a question of the walk,
        # asked when the rule first reads it: only the statuses that the code reads multiply its paths. The limits of the
        # fields go unasked: asked by the code, each is a path of its own, and a flow has the fields of all its aggregates
        # twice.
        def flow(flow)
          plan = flow.plan
          kinds = flow.parts.to_h { |part| [part.aggregate_name, part.operation.aggregate] }
          created = flow.parts.select { |part| part.operation.verb == :creates }.map(&:aggregate_name)
          hidden, names = kinds.keys.partition { |name| plan.sights.fetch(name).hidden? }
          names.each { |name| sight(flow, plan, kinds.fetch(name), name) }
          flow.postconditions.each { |rule| ensures(flow, rule, kinds, names, hidden, created) }
        end

        private

        # What the reads of another module answer is computed in every call, whether a rule asks for it or not.
        def sight(flow, plan, kind, name)
          return if plan.sights.fetch(name).own?

          statuses(kind).each do |status|
            walk(flow.to_s, [Limited.new("sight_#{name}", kind.fields)]) { |values| sight_of(plan, kind, name, values.fetch(0), status) }
          end
        end

        def ensures(flow, rule, kinds, names, hidden, created)
          plan = flow.plan
          states = names.flat_map do |name|
            fields = kinds.fetch(name).fields
            [Limited.new("before_#{name}", created.include?(name) ? [] : fields), Limited.new("after_#{name}", fields)]
          end
          chosen = names.flat_map { |name| [:"status_before_#{name}", :"status_after_#{name}"] }
          made = flow.parts.filter_map { |part| part.operation.aggregate if part.operation.verb == :creates }
          walk(flow.to_s, [*states, Limited.new("input", plan.input.fields)], chosen) do |values, choices|
            given = input_of(plan, values.fetch(states.size))
            sides = [0, 1].map do |side|
              Side.new(names) do |name|
                next if side == 0 && created.include?(name)

                at = names.index(name).to_i * 2 + side
                kind = kinds.fetch(name)
                # One that a part creates may be read under another name too, and didn't exist before under that one either.
                may_be_new = side == 0 && made.include?(kind)
                status = one_of(may_be_new ? [*statuses(kind), ABSENT] : statuses(kind), choices.fetch(at))
                sight_of(plan, kind, name, values.fetch(at), status) unless status.is_a?(String)
              end
            end
            rule.holds?(Seen.new(sides.fetch(0), hidden, []), Seen.new(sides.fetch(1), hidden, []), given)
          end
        end

        # One of the statuses, asked of the walk: every one of them takes a path.
        def one_of(statuses, choice)
          at = (0...(statuses.size - 1)).find { |index| choice == index }
          statuses.fetch(at || (statuses.size - 1))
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

        # The block is given what stands for each list of unknowns, and for each of the `chosen` numbers.
        def walk(subject, unknowns, chosen = [])
          paths = @solver.paths(*unknowns.flat_map(&:names), *chosen, looked: true) do |*integers|
            values = unknowns.map { |one| one.symbolic(integers.shift(one.names.size)) }
            Ending.watched { Current.judging { yield(values, integers) } } if values.none?(&:nil?)
          end
          @past ||= subject if paths.size > Prover::Exploration::MAX_PATHS
        end
      end
    end
  end
end
