# frozen_string_literal: true

module Pinky
  module Internal
    class Search
      # The calls of one operation or flow from one state: each of `ids`, the aggregates it is made on, with each input that
      # is tried. An input is one value for each field, and `given` has the values of each, by the field's name. When there
      # are more inputs than `limit`, exactly `limit` of them are tried (RFC 0023). They are made one at a time, so no list
      # of them ever exists.
      class Inputs
        include Enumerable

        MASK = 0xFFFFFFFFFFFFFFFF
        private_constant :MASK

        # How many inputs there are, tried or not, for one of `ids`.
        attr_reader :count

        # `chosen` keeps the places that were worked out, by their count.
        def initialize(given, ids:, limit:, chosen:)
          @given = given
          @ids = ids
          @limit = limit
          @chosen = chosen
          @count = given.values.map(&:size).reduce(1, :*)
        end

        def each
          return to_enum(:each) { size } unless block_given?

          @ids.each { |id| inputs { |input| yield(id.empty? ? input : { **id, **input }) } }
        end

        # How many calls are made.
        def size = @ids.size * [@count, @limit].min

        # Whether a call is made without some of its inputs.
        def left_out? = @count > @limit && @ids.any?

        # The values that each field in `names` had in some input that is tried, with those it had `before`, in the order
        # that the search gives them.
        def tried(names, before = nil)
          names.to_h { |name| [name, tried_for(name, before&.fetch(name) || [])] }.freeze
        end

        # Which inputs are tried when there are too many: `limit` different places among `count`, the same on every machine.
        # It is Fisher and Yates's shuffle, stopped once it has enough. Part of what Pinky guarantees, so changing it, or
        # `word`, needs an RFC (RFC 0023, "Which inputs are chosen").
        def self.places(count, limit)
          words = (count.bit_length + 63) / 64 + 1
          # escape: an empty hash doesn't say what it will hold.
          moved = {} #: Hash[Integer, Integer]
          Array.new(limit) do |i|
            number = (0...words).reduce(0) { |all, w| (all << 64) | word(i * words + w) }
            at = i + number % (count - i)
            place = moved.fetch(at, at)
            moved[at] = moved.fetch(i, i)
            place
          end
        end

        # The nth output of SplitMix64, from the seed 0.
        def self.word(n)
          z = ((n + 1) * 0x9E3779B97F4A7C15) & MASK
          z = ((z ^ (z >> 30)) * 0xBF58476D1CE4E5B9) & MASK
          z = ((z ^ (z >> 27)) * 0x94D049BB133111EB) & MASK
          z ^ (z >> 31)
        end

        private

        # The last field varies fastest, in both: an input's place is where it stands in the whole list.
        def inputs
          names = @given.keys
          return places.each { |place| yield at(place) } if left_out?

          first, *others = @given.values
          return yield({}) unless first

          # With a block, Ruby makes one combination at a time. This runs for every call of a search, so it makes one hash and
          # no list of pairs.
          first.product(*others) do |values|
            # escape: an empty hash doesn't say what it will hold.
            input = {} #: Hash[Symbol, field_value]
            names.each_with_index { |name, at| input[name] = values.fetch(at) }
            yield input
          end
        end

        def places = @chosen[@count] ||= Inputs.places(@count, @limit)

        def at(place)
          strides.to_h { |name, (values, stride)| [name, values.fetch(place / stride % values.size)] }
        end

        # The values of each field, with how many places apart two of them that follow each other are.
        def strides
          @strides ||= begin
            stride = @count
            @given.to_h { |name, values| [name, [values, stride /= values.size]] }
          end
        end

        def tried_for(name, before)
          return before if before.size == @given.fetch(name).size

          values, stride = strides.fetch(name)
          return values.dup.freeze unless left_out?

          seen = places.map { |place| place / stride % values.size }.uniq
          values.each_with_index.select { |value, at| seen.include?(at) || before.include?(value) }.map(&:first).freeze
        end
      end
    end
  end
end
