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

          # Whether a search reached the states. Without one, no call can be made.
          def searched? = !@search.nil?

          # The Search::Result that the states come from.
          def search = @search || raise(ArgumentError, "no search reached a state")

          # Gives the block each Try, and returns the Bound. A call counts as compared when the block gives true: it got through and was compared. `own`, `elsewhere` and `other` are the comparison's ids: of the record, of none in this
          # store, and of another kind. `elsewhere` and `other` are nil when they aren't asked. `past` are the fields that are also given what is past their limits.
          def each(operation, own:, elsewhere:, other:, past:)
            fields = operation.input.fields
            starts = operation.verb == :creates ? [From.new(id: own, real: nil, state: nil, ids: strangers, steps: [])] : starts(operation.aggregate, own, elsewhere, other)
            # Where the calls from each start end, in the list of them all.
            total = 0
            ends = starts.map { |from| total += fields.reduce(1) { |all, field| all * choices(operation, field, from, past).size } }
            places = total > @most ? Search::Inputs.places(total, @most) : (0...total)
            compared = 0
            places.each do |place|
              at = ends.bsearch_index { |last| place < last } || raise(ArgumentError, "no call #{place}")
              from = starts.fetch(at)
              compared += 1 if yield(try(operation, from, input(operation, fields, from, past, place - (at.zero? ? 0 : ends.fetch(at - 1)))))
            end
            Bound.new(tried: [total, @most].min, calls: total, compared:, search:)
          end

          # Gives the block each Played call of a whole flow, or of an operation, from every start of `kinds` (`starts_of`), with the values
          # that the search tries, and one past each limit. A call counts as compared when the block gives true. Returns the
          # Bound. The states that the search reached and those made from the
          # rules each have a share of their own, MOST calls at most: else the many calls from one kind would leave few for the other.
          # Without `made`, only from those that the search reached.
          def each_call(called, kinds, made: true)
            fields = inputs(called)
            reached, made = starts_of(kinds).partition(&:steps).then { |ran, others| [ran, made ? others : []] }
            compared = 0
            tried = [reached, made].map do |starts|
              given = starts.map { |start| fields.map { |field| flow_choices(called, field, start, kinds) } }
              total = 0
              ends = given.map { |lists| total += lists.reduce(1) { |all, list| all * list.size } }
              places = total > @most ? Search::Inputs.places(total, @most) : (0...total)
              places.each do |place|
                at = ends.bsearch_index { |last| place < last } || raise(ArgumentError, "no call #{place}")
                start = starts.fetch(at)
                place -= ends.fetch(at - 1) unless at.zero?
                # The last field varies fastest.
                lists = given.fetch(at)
                values = fields.each_index.reverse_each.map { |one| lists.fetch(one).then { |list| place, chosen = place.divmod(list.size); [fields.fetch(one).name, list.fetch(chosen)] } }.reverse.to_h
                steps = start.steps
                compared += 1 if yield(Played.new(start:, values:, run: steps && Run.new(steps: [*steps, Run::Step.new(kind: :call, operation: called, values:)])))
              end
              [total, [total, @most].min]
            end
            Bound.new(tried: tried.sum(&:last), calls: tried.sum(&:first), compared:, search:, reached: reached.size, made: made.size)
          end

          # Whether the search found every state within its bounds: its last step reached no new one, and it left no input out (#182,
          # decision 3a). Only then can a row say "every run within these limits".
          def every_state? = search.exhausted && !search.coverage.deeper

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
          # own, MADE at most, and those that break a rule of their aggregate are left out: chosen together, a state of many kinds would
          # almost never keep the rules of all of them. Then every pairing of them is a state, MADE at most, chosen with RFC 0023's shuffle, the
          # same on every machine: a rule about several aggregates can need any two records together. Each record has its own id, and an id
          # field gets one of them, or an id of each kind that is in no record: a record can name one that is gone, or not there yet.
          def made(kinds)
            ids = kinds.each_with_index.to_h { |kind, at| [kind, Run.made(kind, at + 1)] }
            named = [*ids.values, *kinds.map { |kind| Run.missing(kind) }]
            records = kinds.to_h { |kind| [kind, records(kind, named)] }.reject { |_, found| found.empty? }
            total = records.values.reduce(records.empty? ? 0 : 1) { |all, found| all * found.size }
            places = total > MADE ? Search::Inputs.places(total, MADE) : (0...total)
            places.map do |place|
              system = records.to_h { |kind, found| place, at = place.divmod(found.size); [ids.fetch(kind), found.fetch(at)] }
              Start.new(system: system.freeze, steps: nil)
            end
          end

          def records(kind, ids)
            lists = kind.fields.map { |field| field.type == Id ? ids : search.bounds.tries(field) }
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
          # tries, with one past each limit. A value that `keep:` gives back to a field of `called` is tried too.
          def flow_choices(called, field, start, kinds)
            kind = field.kind
            return [*start.system.keys.select { |id| id.kind == kind }, Run.missing(kind)] if field.type == Id && kind
            return [*start.system.keys, *kinds.map { |one| Run.missing(one) }] if field.type == Id

            tries = search.bounds.tries(field, called)
            field.type == Integer ? [*tries, field.min&.pred, field.max&.succ].compact.uniq : tries
          end

          # What a call takes: a flow's own input, or an operation's id, unless it creates, and its input.
          def inputs(called)
            return called.plan.input.fields if called < Pinky::Flow

            # escape: what isn't a flow is an operation.
            operation = called #: singleton(Operation)
            operation.verb == :creates ? operation.input.fields : [operation.id_field, *operation.input.fields]
          end

          # Two ids that are in no record, since a rule can compare them.
          def strangers = @strangers ||= %w[one two].map { |key| Internal.id(Aggregate, "stranger #{key}") }

          def choices(operation, field, from, past)
            return from.ids if field.type == Id

            tries = search.bounds.tries(field, operation)
            return tries unless field.type == Integer && past.include?(field.name)

            [*tries, field.min&.pred, field.max&.succ].compact.uniq
          end

          # The input at this place among those of one start. The last field varies fastest.
          def input(operation, fields, from, past, place)
            fields.reverse.to_h do |field|
              values = choices(operation, field, from, past)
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
