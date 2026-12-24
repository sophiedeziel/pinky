# frozen_string_literal: true

module Pinky
  # The only way to act on an aggregate: it creates, changes or reads one (RFC 0004). An app writes `decide`, from the
  # state and the input to the events that happen. When the operation creates, there is no state yet: `decide`, the
  # guards and the postconditions are then given everything but the state before.
  class Operation
    extend Internal::Inputs

    class << self
      # What the operation does, `:creates`, `:changes` or `:reads`, and the aggregate it does it to.
      attr_reader :verb, :aggregate

      def creates(aggregate) = act(:creates, aggregate)
      def changes(aggregate) = act(:changes, aggregate)
      def reads(aggregate) = act(:reads, aggregate)

      # Declares the events that `decide` may give. Without any, returns those declared.
      def emits(*events)
        return (@emits || []).freeze if events.empty?
        if @emits
          Internal.misdeclared "#{self} has two emits lines",
                               "name every event in one."
        end

        events.each do |event|
          next if event.is_a?(Class) && event < Event

          Internal.misdeclared "#{self} emits classes under Pinky::Event, got #{event.inspect}",
                               "name the events' classes."
        end
        @emits = events.uniq.freeze
      end

      # Declares a guard: the call is refused with the code `refusal` unless the block holds.
      # escape: refusal: is required, and has a default only so that leaving it out gets a message with a next step.
      def requires(sentence, refusal: nil, next: nil, &condition) # steep:ignore DifferentMethodParameterKind, IncompatibleAssignment
        guard = Internal::Guard.new(sentence:, condition:, refusal:, next:)
        check_new(sentence, guards)
        @guards = [*guards, guard].freeze
      end

      # Declares a postcondition: a rule comparing the state after with the state before and the input.
      def ensures(sentence, refusal: nil, next: nil, accept: nil, because: nil, &condition)
        rule = Internal::Rule.new(sentence:, condition:, refusal:, next:, accept:, because:)
        check_new(sentence, postconditions)
        @postconditions = [*postconditions, rule].freeze
      end

      # Declares what the call answers. A name alone is a field: of the aggregate for a read, of an emitted event
      # otherwise. A name with a type is a method of the aggregate. Without any, returns those declared, as a hash of
      # names to a typed Internal::Field, or nil for a name alone.
      def answers(*names, **computed)
        return (@answers || {}).freeze if names.empty? && computed.empty?
        if @answers
          Internal.misdeclared "#{self} has two answers lines",
                               "name every value in one."
        end

        unless names.all?(Symbol) && (names + computed.keys).uniq!.nil?
          Internal.misdeclared "#{self} answers with names, each a Symbol given once",
                               "write answers :one, two: Integer."
        end
        typed = computed.to_h { |name, type| [name, Internal::Field.declare(name, type)] }
        @answers = names.to_h { |name| [name, nil] }.merge(typed).freeze
      end

      # The guards and the postconditions as declared, in order.
      def guards = (@guards || []).freeze
      def postconditions = (@postconditions || []).freeze

      # The name of the aggregate's id in the input and in the answer. Nobody declares it (RFC 0008, "The DSL").
      def id_name = Internal::Names.id_of(aggregate)

      private

      def act(verb, aggregate)
        if @verb
          Internal.misdeclared "#{self} #{@verb} #{@aggregate} already",
                               "keep one: an operation acts on one aggregate, and a flow on several."
        end
        unless aggregate.is_a?(Class) && aggregate < Aggregate
          Internal.misdeclared "#{self} #{verb} a class under Pinky::Aggregate, got #{aggregate.inspect}",
                               "name the aggregate's class."
        end

        @verb = verb
        @aggregate = aggregate
      end

      def check_new(sentence, declared)
        return if declared.none? { |other| other.sentence == sentence }

        Internal.misdeclared "#{self} says #{sentence.inspect} twice",
                             "remove one, or say how they differ: a sentence names its condition."
      end

      # A subclass would have `decide` without the guards, so there is none.
      def inherited(kind)
        super
        return if equal?(Operation)

        Internal.misdeclared "an operation can't inherit from another: #{name || "this one"} is already one",
                             "write class Name < Pinky::Operation, and declare everything it needs."
      end
    end
  end
end
