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
        @evolve ||= Internal::Evolve.new(self)
        @evolve.instance_eval(&lines) if lines
        @evolve
      end

      # Declares a rule about one state, which must hold after every step.
      def invariant(sentence, **options, &condition)
        rule = Internal::Rule.new(sentence:, condition:, **options)
        if invariants.any? { |r| r.sentence == sentence }
          Internal.misdeclared "the invariant #{sentence.inspect} is declared twice",
                               "remove one, or say how they differ: a sentence names its rule."
        end

        @invariants = [*invariants, rule].freeze
      end

      # The invariants as declared, in order.
      def invariants = @invariants || [].freeze

      private

      # A subclass would have the fields without the rules, so there is none.
      def inherited(kind)
        super
        return if equal?(Aggregate)

        Internal.misdeclared "an aggregate can't inherit from another: #{name || "this one"} is already one",
                             "write class Name < Pinky::Aggregate, and declare its own fields and rules."
      end
    end
  end
end
