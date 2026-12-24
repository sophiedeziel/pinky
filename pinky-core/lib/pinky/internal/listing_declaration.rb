# frozen_string_literal: true

module Pinky
  module Internal
    # Whether a listing is declared whole. Like an operation's, its lines may come in any order, so they are compared
    # only once it is used.
    class ListingDeclaration
      def self.check(listing) = new(listing).check

      def initialize(listing)
        @listing = listing
      end

      # Raises ArgumentError at the first thing that is missing or doesn't fit.
      def check
        fail_with "doesn't say what it lists", "add reads, with the aggregate." unless @listing.aggregate

        if @listing.answers.key?(@listing.id_name)
          fail_with "answers #{@listing.id_name}, which every row has already", "remove it from answers."
        end
        Answers.check(@listing, @listing.aggregate, @listing.answers)
        check_where
      end

      private

      # A block that asks for more than it is given would silently get nil in place of the input.
      def check_where
        where = @listing.where
        given = @listing.input.fields.any? ? 2 : 1
        return if where.nil? || where.condition.parameters.count { |kind, _| %i[req opt].include?(kind) } <= given

        fail_with "gives #{given} values to the block of where, which asks for more",
                  "write where { |state, input| … }, and give the listing an input to have one."
      end

      def fail_with(problem, next_step) = Internal.misdeclared("#{@listing} #{problem}", next_step)
    end
  end
end
