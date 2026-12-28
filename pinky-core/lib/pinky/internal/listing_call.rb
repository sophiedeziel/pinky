# frozen_string_literal: true

module Pinky
  module Internal
    # One call of a listing. Its input is judged first, as an operation's is. Then it folds every event stream of its kind in
    # one transaction, so that the answer comes from one moment (RFC 0006). It never goes through Call: a listing
    # decides nothing, so it has no guard, no event and no rule, and nothing is ever not found.
    #
    # It folds every aggregate of the kind while the transaction holds the store, even to answer one row, and every
    # other call waits until it is done, writes included: a printer's status update pauses behind a listing of all the
    # printers. So its cost is a pause on writes, not only a slow read. RFC 0006 accepts that for the store in memory,
    # and leaves paging and indexes to later.
    class ListingCall
      def initialize(listing, store)
        ListingDeclaration.check(listing)
        @listing = listing
        @store = store
      end

      def run(values, unnamed = [])
        return Answer.new(refusal: Input.refusal(name_inputs)) if unnamed.any?

        input = @listing.input.judge(values)
        return Answer.new(refusal: input) if input.is_a?(Refusal)

        Current.transaction(@store) { |transaction| Answer.new(value: rows(transaction, input)) }
      end

      private

      def kind = @listing.aggregate

      # One row for each aggregate that meets the condition, with its id. They are in no promised order, and none is
      # made here: neither a sort nor a shuffle.
      def rows(transaction, input)
        transaction.list(kind).filter_map do |id, events|
          state = kind.evolve.fold(events)
          next unless state && meets?(state, input)

          { @listing.id_name => id, **Answers.read(@listing, state, @listing.answers) }.freeze
        end
      end

      def meets?(state, input)
        where = @listing.where
        return true unless where

        @listing.input.fields.any? ? where.holds?(state, input) : where.holds?(state)
      end

      # What to say to a call that gave a value without its name, in the listing's own words.
      def name_inputs
        first = @listing.input.fields.first&.name
        first ? "every input is given by name, such as #{first}: …" : "this takes no input"
      end
    end
  end
end
