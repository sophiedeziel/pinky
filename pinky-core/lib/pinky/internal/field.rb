# frozen_string_literal: true

module Pinky
  module Internal
    # One named value as declared: its name, its type and, for an Integer, its limits. Both limits are inclusive.
    # The declaration is plain data, so that the checker and the prover can read it as well as the runtime.
    class Field < Data.define(:name, :type, :min, :max)
      # The types of v0.1.0 (RFC 0008, "Types"). An Integer is a Ruby Integer: never a Float, and never true or false.
      TYPES = [Integer, String, Id].freeze

      def self.declare(name, type, min: nil, max: nil)
        raise ArgumentError, "a field's name is a Symbol, got #{name.inspect}" unless name.is_a?(Symbol)
        raise ArgumentError, "#{name}: the type must be one of #{TYPES.join(", ")}, got #{type.inspect}" unless TYPES.include?(type)

        unless type == Integer || (min.nil? && max.nil?)
          raise ArgumentError, "#{name}: only an Integer field has limits"
        end
        [min, max].compact.each do |limit|
          raise ArgumentError, "#{name}: a limit is an Integer, got #{limit.inspect}" unless limit.is_a?(Integer)
        end
        raise ArgumentError, "#{name}: min #{min} is above max #{max}" if min && max && min > max

        new(name:, type:, min:, max:)
      end

      # What is wrong with `value` for this field, as a sentence, or nil when nothing is.
      def problem(value)
        return "#{name} must be #{article} #{type_name}, got #{value.inspect}" unless value.is_a?(type)
        return "#{name} must be at least #{min}, got #{value}" if min && value < min
        return "#{name} must be at most #{max}, got #{value}" if max && value > max

        nil
      end

      private

      def type_name = type == Id ? "id" : type.name.downcase

      def article = type == Integer || type == Id ? "an" : "a"
    end
  end
end
