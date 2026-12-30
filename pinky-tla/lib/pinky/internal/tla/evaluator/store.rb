# frozen_string_literal: true

require_relative "values"

module Pinky
  module Internal
    module TLA
      class Evaluator
        # It has a value, and nobody can say which without knowing the records that a Store leaves open.
        class Unfollowed < StandardError; end

        # All the records of an aggregate, when only some are known: those in `records`, by id, and the ids in `missing`, which
        # have none. Of the others nothing is known, not even whether there are any, so whatever depends on them raises Unfollowed.
        # They are the same ones in every store that a step makes from this one.
        #
        # Every method of Function that isn't answered here goes through `pairs`, and so stops.
        class Store < Values::Function
          def initialize(records, missing: [], others: Object.new)
            super(records)
            Values.alike(records.keys + missing)
            @missing = missing
            @others = others
          end

          def pairs = unfollowed("every record of a store")

          def has?(key)
            return true if @pairs.keys.map { |one| Values.same?(one, key) }.any?

            @missing.map { |one| Values.same?(one, key) }.any? ? false : unfollowed("whether a store has a record that nothing is known about")
          end

          def at(key) = has?(key) ? Values::Function.new(@pairs).at(key) : Values.unclear("a store that has nothing for #{Values.called(key)}", key)
          def put(key, value) = has?(key) ? with(Values::Function.new(@pairs).put(key, value).pairs) : Values.unclear("a store that has nothing for #{Values.called(key)}", key)

          # This store, and the records of `other` where this one has nothing. `other` is no store: its records would have to be known.
          def over(other) = with(@pairs.merge(other.pairs.reject { |key, _| has?(key) }))

          # f @@ store: what f has, and this store for every other id. The others stay as they are, whatever they are.
          def under(other) = with(@pairs.merge(other.pairs))

          # Its ids can be asked for, and not gone over.
          def domain = Values::Group.new(-> { unfollowed("every id of a store") }) { |key| has?(key) }

          def same?(other)
            return unfollowed("whether two stores have the same records") unless other.is_a?(Store) && other.others.equal?(@others)

            ids = [*@pairs.keys, *other.records.keys].uniq
            ids.map { |id| [has?(id), other.has?(id)].then { |ours, theirs| ours && theirs ? Values.same?(at(id), other.at(id)) : ours == theirs } }.all?
          end

          protected

          attr_reader :others

          def records = @pairs

          private

          def with(records) = Store.new(records, missing: @missing, others: @others)
          def unfollowed(what) = raise(Unfollowed, what)
        end
      end
    end
  end
end
