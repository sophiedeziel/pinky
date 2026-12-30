# frozen_string_literal: true

module Pinky
  # A read over many aggregates of one kind (RFC 0006, "Listing many aggregates"). For each aggregate that meets `where`,
  # it answers with the id and the fields it names. Its order isn't promised (RFC 0008, "What is public").
  #
  # Nothing is decided from it: it emits nothing, and it is not a part of a flow.
  class Listing
    extend Internal::Inputs
    extend Internal::Answers
    extend Internal::Keywords

    class << self
      # The aggregate it lists.
      attr_reader :aggregate

      def reads(aggregate)
        if @aggregate
          Internal.misdeclared "#{self} reads #{@aggregate} already",
                               "keep one: a listing reads one kind of aggregate."
        end
        unless aggregate.is_a?(Class) && aggregate < Aggregate
          Internal.misdeclared "#{self} reads a class under Pinky::Aggregate, got #{aggregate.inspect}",
                               "name the aggregate's class."
        end

        @aggregate = aggregate
      end

      # With a block, declares which aggregates it answers about: those for which the block holds. The block is given the
      # state and the input, or the state alone when there is no input. It is pure, like a guard, and gives true or false.
      # Without one, returns the condition, or nil when the listing answers about every aggregate.
      def where(&condition)
        return @where unless condition
        Internal.misdeclared "#{self} has two where lines", "join the conditions in one block, with &&." if @where

        @where = Internal::Where.new(listing: self, condition:)
      end

      # The name of each row's id: `:sailing_id` for `Crossings::Sailing` (RFC 0008, "The DSL").
      def id_name = Internal::Names.id_of(aggregate)

      private

      def _pinky_keywords = %i[reads where input answers]

      # A subclass would have the condition without being declared whole, so there is none.
      def inherited(kind)
        super
        return if equal?(Listing)

        Internal.misdeclared "a listing can't inherit from another: #{name || "this one"} is already one",
                             "write class Name < Pinky::Listing, and declare everything it needs."
      end
    end
  end
end
