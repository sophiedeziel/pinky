# frozen_string_literal: true

module Pinky
  module Internal
    # A value that can't be built because a field passes its `min:` or its `max:`. It is a Pinky::Violation like the
    # others, so an app sees nothing new. The proof reports one of a state once, about the operation (RFC 0007).
    class PastLimit < Violation
      # What was being built, and the name of the field.
      attr_reader :of, :field

      # The block gives the message, and only when it is read. The message says the number, so writing it during a proof
      # would look like the app putting an unknown value into words.
      def initialize(of:, field:, &words)
        super()
        @of = of
        @field = field
        @words = words
      end

      def message = to_s

      def to_s = @message ||= @words.call
    end

    # A set of named values, declared with `field :name, Type`. A value is immutable, compares by value, and makes a
    # changed copy with `with`. Every field is required.
    class Value
      class << self
        def field(name, type, min: nil, max: nil)
          declared = Field.declare(name, type, min:, max:)
          if fields.any? { |f| f.name == name }
            Internal.misdeclared "#{name} is declared twice",
                                 "remove one of the two, or rename it."
          end
          if method_defined?(name)
            Internal.misdeclared "#{name} can't be a field: it is already a method of every value",
                                 "give the field another name."
          end

          own_fields << declared
          attr_reader name
        end

        # The fields as declared, in order.
        def fields
          # escape: Ruby's own signature says only that a superclass is some class.
          parent = superclass #: untyped
          parent.respond_to?(:fields) ? parent.fields + own_fields : own_fields.dup
        end

        # What is wrong with `values` for these fields, as a sentence, or nil when nothing is. The first field that is
        # wrong, in declared order, gives the answer, so the same values always get the same one.
        def problem(values, fields = self.fields)
          names = fields.map(&:name)
          unknown = (values.keys - names).sort_by(&:to_s)
          fields.each do |f|
            unless values.key?(f.name)
              typo = unknown.find { |name| Names.closest(name, names - values.keys) == f.name }
              return typo ? Names.unknown(typo, f.name) : "#{f.name} is missing"
            end

            found = f.problem(values[f.name])
            return found if found
          end
          Names.unknown(unknown.first, Names.closest(unknown.first, names)) if unknown.any?
        end

        # The name of the field whose limit these values pass, when that is what `problem` says of them, or nil. It puts
        # no value into words.
        def past_limit(values)
          fields.each do |f|
            return unless values.key?(f.name)
            return f.name if f.past_limit?(values[f.name])
            return if f.problem(values[f.name])
          end
          nil
        end

        # A copy that has only what every String has. Ruby notes on a text whether it is valid and all ASCII, and the note can
        # be out of date: after `slice!`, or for "é" encoded in Big5-HKSCS. `strip` and == go by it. So the copy gets another
        # encoding for a moment, which drops the note. `-text` could give an equal text that has a wrong one.
        def plain(text)
          copy = String.new(text)
          copy.b.force_encoding(Encoding::UTF_8).force_encoding(copy.encoding).freeze
        end

        # Whether Ruby can work with every character of a text. Many of its methods, such as `strip`, raise for one that
        # isn't valid in its encoding, and for an encoding that Ruby only has a name for, such as UTF-7.
        def readable?(text)
          copy = plain(text)
          !copy.encoding.dummy? && copy.valid_encoding?
        end

        private

        def own_fields = (@own_fields ||= [])
      end

      # Values that don't fit the fields are a bug in the code that builds them, so they raise Pinky::Violation, which a
      # bare `rescue` in that code can't swallow. A caller's input is judged by Input.judge instead, which refuses.
      def initialize(**values)
        past = self.class.past_limit(values)
        raise PastLimit.new(of: self.class, field: past) { unbuildable(self.class.problem(values).to_s) } if past

        found = self.class.problem(values)
        raise Violation, unbuildable(found) if found

        # A text is kept as a plain String, whatever subclass of it was given, so that production and the prover agree on
        # what it does.
        values.each { |name, value| instance_variable_set(:"@#{name}", value.is_a?(String) ? Value.plain(value) : value) }
        freeze
      end

      def with(**changes) = self.class.new(**field_values, **changes)

      def to_h = field_values

      def ==(other) = other.instance_of?(self.class) && other.to_h == to_h
      alias eql? ==

      def hash = [self.class, to_h].hash

      def inspect = "#<#{self.class.name || "value"} #{to_h.map { |name, value| "#{name}: #{value.inspect}" }.join(", ")}>"
      alias to_s inspect

      private

      def unbuildable(found)
        "#{self.class.name || "a value"} can't be built: #{found}#{"." unless found.end_with?("?")}\n" \
          "Next: correct the code that builds it."
      end

      def field_values = self.class.fields.to_h { |f| [f.name, public_send(f.name)] }
    end
  end
end
