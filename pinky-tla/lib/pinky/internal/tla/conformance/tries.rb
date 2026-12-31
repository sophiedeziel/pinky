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

          # How far a comparison went: the calls made, how many there are, how many of those made got through the code's guards and were compared,
          # and the search that the states come from. A refused call is tried, but it isn't counted as compared (#421).
          Bound = Data.define(:tried, :calls, :compared, :search) do
            # @implements Bound

            def words
              "#{Levels.grouped(tried)} of #{Levels.grouped(calls)} calls tried, and #{Levels.grouped(compared)} of them got through and were compared, " \
                "from the states of a search: #{Levels::Search.of(search).words}"
            end
          end

          # Why no real call was made: no search reached a state. So it is with pnk check --no-search (RFC 0029), and after a check that has no answer.
          NOT_SEARCHED = "no search gave states to start real calls from, so none was made"

          # Where calls start. `ids` are those that a field can be given.
          From = Data.define(:id, :real, :state, :ids, :steps)
          private_constant :From

          # From the states that a check reached, with the search that reached them. One that has no search gives no call.
          def self.of(reached) = new(reached, reached.search)

          def initialize(reached, search, most: MOST)
            @reached = reached
            @search = search
            @most = most
          end

          # Whether a search reached the states. Without one, `each` and `states` can't be asked.
          def searched? = !@search.nil?

          # Gives the block each Try, and returns the Bound. A call counts as compared when the block gives true: it got through and was compared. `own`, `elsewhere` and `other` are the comparison's ids: of the record, of none in this
          # store, and of another kind. `elsewhere` and `other` are nil when they aren't asked. `past` are the fields that are also given what is past their limits.
          def each(operation, own:, elsewhere:, other:, past:)
            search = @search or raise(ArgumentError, "no search reached a state")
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

          # Two ids that are in no record, since a rule can compare them.
          def strangers = @strangers ||= %w[one two].map { |key| Internal.id(Aggregate, "stranger #{key}") }

          def choices(field, from, past)
            return from.ids if field.type == Id

            tries = (@search || raise(ArgumentError, "no search reached a state")).bounds.tries(field)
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
