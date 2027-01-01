# frozen_string_literal: true

require "pinky/internal/proof"

module Pinky
  module Internal
    module TLA
      module Conformance
        # The real calls that an operation is compared with when the prover can't follow it: from each state that the search of the app reached, with
        # the values that it tries, and one past each limit (RFC 0016, "How strong the answer is"). It never searches by itself.
        #
        #   Tries.new(reached, search) # a Proof::Reached, and the Search::Result of the search that filled it
        #   Tries.of(checked.reached)  # what pnk check reached (#183)
        class Tries
          # The most calls of one operation. When there are more, these are chosen as the search chooses its inputs, the same on every machine.
          # Calls at equal distances would give some fields the same value each time.
          MOST = 20_000

          # A call: the id and the values as the comparison names them, the state before or nil, and the run that leads to it and makes it.
          Try = Data.define(:id, :state, :values, :run)

          # The most states made from the rules for one module, beside those that the search reached.
          MADE = 1_000

          # How far a comparison went: the calls made, how many there are, how many of those made got through the code's guards and were compared,
          # and the search that the states come from. A refused call is tried, but it isn't counted as compared (#421). A whole flow also starts
          # from states made from the rules: `reached` and `made` count both kinds of state then.
          Bound = Data.define(:tried, :calls, :compared, :search, :reached, :made) do
            # @implements Bound

            def initialize(tried:, calls:, compared:, search:, reached: nil, made: nil) = super

            def words
              from = made ? "from #{Levels.grouped(reached || 0)} states that a search reached and #{Levels.grouped(made)} made from the rules" : "from the states of a search"
              "#{Levels.grouped(tried)} of #{Levels.grouped(calls)} calls tried, and #{Levels.grouped(compared)} of them got through and were compared, " \
                "#{from}: #{Levels::Search.of(search).words}"
            end
          end

          # Why no real call was made: no search reached a state. So it is with pnk check --no-search (RFC 0029), and after a check that has no answer.
          NOT_SEARCHED = "no search gave states to start real calls from, so none was made"

          # A state of the whole store that a flow starts from: every record by its id, and the steps of the run that leads to it. A state made
          # from the rules has no run.
          Start = Data.define(:system, :steps)

          # A call of a whole flow: where it starts, its input, and the run that leads to it and makes it, or nil from a state made from the rules.
          Played = Data.define(:start, :values, :run)

          # Where calls start. `ids` are those that a field can be given.
          From = Data.define(:id, :real, :state, :ids, :steps)
          private_constant :From

          # From the states that a check reached, with the search that reached them. One that has no search gives no call.
          def self.of(reached) = new(reached, reached.search)

          def initialize(reached, search, most: MOST)
            @reached = reached
            @search = search
            @most = most
            # escape: an empty hash doesn't say what it will hold.
            @starts = {} #: Hash[Array[kind], Array[Start]]
          end

          # Whether a search reached the states. Without one, `each` and `states` can't be asked.
          def searched? = !@search.nil?

          # Gives the block each Try, and returns the Bound. A call counts as compared when the block gives true: it got through and was compared. `own`, `elsewhere` and `other` are the comparison's ids: of the record, of none in this
          # store, and of another kind. `elsewhere` and `other` are nil when they aren't asked. `past` are the fields that are also given what is past their limits.
          def each(operation, own:, elsewhere:, other:, past:)
            fields = operation.input.fields
            starts = operation.verb == :creates ? [From.new(id: own, real: nil, state: nil, ids: strangers, steps: [])] : starts(operation.aggregate, own, elsewhere, other)
            # Where the calls from each start end, in the list of them all.
            total = 0
            ends = starts.map { |from| total += fields.reduce(1) { |all, field| all * choices(field, from, past).size } }
            places = total > @most ? Search::Inputs.places(total, @most) : (0...total)
            compared = 0
            places.each do |place|
              at = ends.bsearch_index { |last| place < last } || raise(ArgumentError, "no call #{place}")
              from = starts.fetch(at)
              compared += 1 if yield(try(operation, from, input(fields, from, past, place - (at.zero? ? 0 : ends.fetch(at - 1)))))
            end
            Bound.new(tried: [total, @most].min, calls: total, compared:, search:)
          end

          # Gives the block each Played call of a whole flow, from every start of `kinds` (`starts_of`), with the values that the search tries,
          # and one past each limit. A call counts as compared when the block gives true. Returns the Bound.
          def each_call(flow, kinds)
            fields = flow.plan.input.fields
            starts = starts_of(kinds)
            given = starts.map { |start| fields.map { |field| flow_choices(field, start, kinds) } }
            total = 0
            ends = given.map { |lists| total += lists.reduce(1) { |all, list| all * list.size } }
            places = total > @most ? Search::Inputs.places(total, @most) : (0...total)
            compared = 0
            places.each do |place|
              at = ends.bsearch_index { |last| place < last } || raise(ArgumentError, "no call #{place}")
              start = starts.fetch(at)
              place -= ends.fetch(at - 1) unless at.zero?
              # The last field varies fastest.
              lists = given.fetch(at)
              values = fields.each_index.reverse_each.map { |one| lists.fetch(one).then { |list| place, chosen = place.divmod(list.size); [fields.fetch(one).name, list.fetch(chosen)] } }.reverse.to_h
              steps = start.steps
              compared += 1 if yield(Played.new(start:, values:, run: steps && Run.new(steps: [*steps, Run::Step.new(kind: :call, operation: flow, values:)])))
            end
            made = starts.count { |start| start.steps.nil? }
            Bound.new(tried: [total, @most].min, calls: total, compared:, search:, reached: starts.size - made, made:)
          end

          # Where whole flows start, one set for each module: every state of the store that the search reached, then states made from the
          # rules, with one record of each of `kinds`. Only the code's own rules limit those: a requirement of the spec never does (RFC 0016).
          def starts_of(kinds) = @starts[kinds] ||= [*@reached.systems.map { |steps, system| Start.new(system:, steps:) }, *made(kinds)].freeze

          # Each record of this kind that the search reached, with `own` wherever it holds its own id.
          def states(kind, own)
            raise ArgumentError, "no search reached a state" unless searched?

            starts(kind, own, nil, nil).map { |from| named(from.state || raise(ArgumentError, "no state"), from) }
          end

          private

          def starts(kind, own, elsewhere, other)
            reached = (kind.machine&.statuses || [nil]).flat_map { |status| @reached.of(kind, status) }.uniq(&:state)
            all = reached.map { |place| From.new(id: own, real: place.id, state: place.state, ids: [*place.ids, *strangers], steps: place.steps) }
            all << From.new(id: elsewhere, real: Run.missing(kind), state: nil, ids: strangers, steps: []) if elsewhere
            all << From.new(id: other, real: Run.missing(Aggregate), state: nil, ids: strangers, steps: []) if other
            all
          end

          # Records whose fields get the values that the search tries, one of each kind in a state. Each kind's records are chosen on their
          # own, MADE at most, with RFC 0023's shuffle, the same on every machine, and those that break a rule of their aggregate are left out:
          # chosen together, a state of many kinds would almost never keep the rules of all of them. The nth state has the nth record of each
          # kind, and starts again at the first of a kind that has fewer. Each record has its own id, and an id field gets one of them or an
          # id that is in no record.
          def made(kinds)
            ids = kinds.each_with_index.to_h { |kind, at| [kind, Run.made(kind, at + 1)] }
            records = kinds.to_h { |kind| [kind, records(kind, ids.values)] }.reject { |_, found| found.empty? }
            count = records.values.map(&:size).max || 0
            Array.new(count) { |at| Start.new(system: records.to_h { |kind, found| [ids.fetch(kind), found.fetch(at % found.size)] }.freeze, steps: nil) }
          end

          def records(kind, ids)
            lists = kind.fields.map { |field| field.type == Id ? [*ids, Run.missing(Aggregate)] : search.bounds.tries(field) }
            statuses = kind.machine&.statuses || [nil]
            total = lists.reduce(statuses.size) { |all, list| all * list.size }
            places = total > MADE ? Search::Inputs.places(total, MADE) : (0...total)
            assumed = Proof::Assumed.new(rules: kind.invariants, left_out: {})
            places.filter_map do |place|
              place, status = place.divmod(statuses.size)
              values = lists.map { |list| place, one = place.divmod(list.size); list.fetch(one) }
              state = Proof.state(kind, kind.fields.map(&:name).zip(values).to_h, statuses.fetch(status))
              state if assumed.really_allow?(state)
            end
          end

          # The values that a field of a flow's input is given from a start: the ids there and one in no record, or the values that the search
          # tries, with one past each limit.
          def flow_choices(field, start, kinds)
            kind = field.kind
            return [*start.system.keys.select { |id| id.kind == kind }, Run.missing(kind)] if field.type == Id && kind
            return [*start.system.keys, *kinds.map { |one| Run.missing(one) }] if field.type == Id

            tries = search.bounds.tries(field)
            field.type == Integer ? [*tries, field.min&.pred, field.max&.succ].compact.uniq : tries
          end

          def search = @search || raise(ArgumentError, "no search reached a state")

          # Two ids that are in no record, since a rule can compare them.
          def strangers = @strangers ||= %w[one two].map { |key| Internal.id(Aggregate, "stranger #{key}") }

          def choices(field, from, past)
            return from.ids if field.type == Id

            tries = search.bounds.tries(field)
            return tries unless field.type == Integer && past.include?(field.name)

            [*tries, field.min&.pred, field.max&.succ].compact.uniq
          end

          # The input at this place among those of one start. The last field varies fastest.
          def input(fields, from, past, place)
            fields.reverse.to_h do |field|
              values = choices(field, from, past)
              place, at = place.divmod(values.size)
              [field.name, values.fetch(at)]
            end
          end

          def try(operation, from, values)
            id = from.real
            real = id ? { operation.id_name => id, **values } : values
            run = Run.new(steps: [*from.steps, Run::Step.new(kind: :call, operation:, values: real)])
            Try.new(id: from.id, state: from.state&.then { |state| named(state, from) }, values: values.transform_values { |value| from.state && value == from.real ? from.id : value }, run:)
          end

          # The state with the comparison's id wherever it holds its own, as the values have it: else a call that gives what the record holds
          # would never be compared as one.
          def named(state, from)
            kind = state.class
            # escape: what a field holds, whatever the app's own reader says.
            fields = kind.fields.to_h { |field| [field.name, state.instance_variable_get(:"@#{field.name}")] }
            return state unless fields.value?(from.real)

            Proof.state(kind, fields.transform_values { |value| value == from.real ? from.id : value }, kind.machine&.status_of(state))
          end
        end
      end
    end
  end
end
