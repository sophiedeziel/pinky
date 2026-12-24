# frozen_string_literal: true

module Pinky
  # A thing with an identity whose rules hold as a whole (RFC 0004). An instance is its state at one moment, which is
  # always what replaying its events through `evolve` gives.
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
        raise ArgumentError, "the invariant #{sentence.inspect} is declared twice" if invariants.any? { |r| r.sentence == sentence }

        @invariants = [*invariants, rule].freeze
      end

      # The invariants as declared, in order.
      def invariants = @invariants || [].freeze

      private

      # A subclass would have the fields without the rules, so there is none.
      def inherited(kind)
        super
        return if equal?(Aggregate)

        raise ArgumentError, "an aggregate can't inherit from another: #{name || "this one"} is already one"
      end
    end
  end
end
