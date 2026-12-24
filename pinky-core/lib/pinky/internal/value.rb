# frozen_string_literal: true

module Pinky
  module Internal
    # A set of named values, declared with `field :name, Type`. A value is immutable, compares by value, and makes a
    # changed copy with `with`. Every field is required.
    class Value
      class << self
        def field(name, type, min: nil, max: nil)
          declared = Field.declare(name, type, min:, max:)
          raise ArgumentError, "#{name} is declared twice" if fields.any? { |f| f.name == name }
          raise ArgumentError, "#{name} can't be a field: it is already a method of every value" if method_defined?(name)

          own_fields << declared
          attr_reader name
        end

        # The fields as declared, in order.
        def fields = (superclass.respond_to?(:fields) ? superclass.fields : []) + own_fields

        # What is wrong with `values` for these fields, as a sentence, or nil when nothing is. The first field that is
        # wrong, in declared order, gives the answer, so the same values always get the same one.
        def problem(values)
          fields.each do |f|
            return "#{f.name} is missing" unless values.key?(f.name)

            found = f.problem(values[f.name])
            return found if found
          end
          unknown = values.keys - fields.map(&:name)
          "#{unknown.map(&:inspect).join(", ")} #{unknown.one? ? "is" : "are"} not known here" if unknown.any?
        end

        private

        def own_fields = (@own_fields ||= [])
      end

      # Raises Misuse, an ArgumentError, for values that don't fit the fields. A caller's input is judged by Input.judge instead,
      # which refuses.
      def initialize(**values)
        found = self.class.problem(values)
        raise Misuse, found if found

        values.each { |name, value| instance_variable_set(:"@#{name}", value.is_a?(String) ? -value : value) }
        freeze
      end

      def with(**changes) = self.class.new(**to_h, **changes)

      def to_h = self.class.fields.to_h { |f| [f.name, public_send(f.name)] }

      def ==(other) = other.instance_of?(self.class) && other.to_h == to_h
      alias eql? ==

      def hash = [self.class, to_h].hash

      def inspect = "#<#{self.class.name || "value"} #{to_h.map { |name, value| "#{name}: #{value.inspect}" }.join(", ")}>"
      alias to_s inspect
    end
  end
end
