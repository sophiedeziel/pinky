# frozen_string_literal: true

module Pinky
  # A thing with an identity whose rules hold as a whole (RFC 0004). An instance is its state at one moment, which is
  # always what replaying its events through `evolve` gives.
  #
  # `new` asks for every `field`. So a value that Pinky maintains, such as a count kept equal to a collection (RFC 0004,
  # "Left to later RFCs"), must never be a `field`: adding one would break every `creates` block.
  class Aggregate < Internal::Value
    class << self
      # With a block, declares what each event does to the state. Without one, returns the table of those lines.
      def evolve(&lines)
        table = @evolve ||= Internal::Evolve.new(self)
        table.instance_eval(&lines) if lines
        table
      end

      # Declares a rule about one state, which must hold after every step.
      def invariant(sentence, refusal: nil, next: nil, accept: nil, because: nil, &condition)
        rule = Internal::Rule.new(sentence:, condition:, refusal:, next:, accept:, because:)
        # A second value would always be nil. One with a default, or a splat, has a value of its own.
        if rule.condition.parameters(lambda: true).count { |kind, _| kind == :req } > 1
          Internal.misdeclared "#{self} gives 1 value to the block of #{sentence.inspect}, which asks for more",
                               "write { |state| … }. To compare the state after with the one before, write an ensures in the operation."
        end
        if invariants.any? { |r| r.sentence == sentence }
          Internal.misdeclared "the invariant #{sentence.inspect} is declared twice",
                               "remove one, or say how they differ: a sentence names its rule."
        end

        @invariants = [*invariants, rule].freeze
      end

      # With a block, declares which events may happen in which status, and where each one leads. The state then reads
      # its status by `name`, and only the machine writes it. Without one, returns the machine, or nil.
      def machine(name = nil, refusal: nil, next: nil, accept: nil, because: nil, &moves)
        return @machine unless name || moves
        Internal.misdeclared "#{self} has two machines", "keep one: an aggregate has one status." if @machine

        machine = Internal::Machine.new(name, refusal:, next:, accept:, because:)
        Internal.misdeclared "the machine #{machine.name} needs a block", "add do … end, with its on lines." unless moves
        if method_defined?(machine.name)
          Internal.misdeclared "#{self} has a method #{machine.name} already",
                               "remove the field or the method: the machine alone writes the status."
        end

        machine.instance_eval(&moves)
        attr_reader machine.name
        @machine = machine
      end

      # The invariants as declared, in order.
      def invariants = (@invariants || []).freeze

      private

      def _pinky_keywords = [*super, :evolve, :invariant, :machine]

      # A subclass would have the fields without the rules, so there is none.
      def inherited(kind)
        super
        return if equal?(Aggregate)

        Internal.misdeclared "an aggregate can't inherit from another: #{name || "this one"} is already one",
                             "write class Name < Pinky::Aggregate, and declare its own fields and rules."
      end
    end

    # The status goes along: only an event moves it.
    def with(**) = (machine = self.class.machine) ? machine.put(super, machine.status_of(self)) : super

    def to_h = (machine = self.class.machine) ? { **super, machine.name => machine.status_of(self) } : super
  end
end
