# frozen_string_literal: true

module Pinky
  module Internal
    # A value that can't be built because a field passes its `min:` or its `max:`. Only a check raises it (the prover's
    # ValueMeetsSymbolic): an app in production gets a plain Pinky::Violation. The proof reports one of a state once,
    # about the operation (RFC 0007).
    class PastLimit < Violation
      # What was being built, and the name of the field.
      attr_reader :of, :field

      def initialize(message = nil, of: nil, field: nil)
        super(message)
        @of = of
        @field = field
        @of_state = false
      end

      # Whether it is the state after a step that couldn't be built (Transition), and not another value.
      def of_state? = @of_state

      def of_state!
        @of_state = true
      end
    end

    # A set of named values, declared with `field :name, Type`. A value is immutable, compares by value, and makes a
    # changed copy with `with`. Every field is required.
    class Value
      extend Keywords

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

          add(declared)
        end

        # The fields as declared, in order, in a frozen list. The list is made once, and again only after a field was
        # declared anywhere, here or in a class above. Every value that is built, compared or hashed asks for it, so
        # making it each time was a large part of a search (#117).
        def fields
          kept = @fields
          return kept if kept && @fields_as_of == Value.declared

          # escape: Ruby's own signature says only that a superclass is some class.
          parent = superclass #: untyped
          @fields_as_of = Value.declared
          @fields = (parent.respond_to?(:fields) ? parent.fields + own_fields : own_fields.dup).freeze
        end

        # How many fields were declared so far, in every class of values: Value keeps the count, and is the one asked.
        def declared = @declared || 0

        # Counts one more field. Value is the one told.
        def count_field = @declared = declared + 1

        # What is wrong with `values` for these fields, as a sentence, or nil when nothing is. The first field that is
        # wrong, in declared order, gives the answer, so the same values always get the same one.
        def problem(values, fields = self.fields)
          # Every field is given, and nothing else: no name is missing or unknown, so only the values are judged.
          if values.size == fields.size && fields.all? { |f| values.key?(f.name) }
            fields.each { |f| (found = f.problem(values[f.name])) && (return found) }
            return
          end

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

        # What `new` raises for these values, or nil when they fit.
        def unfit(values)
          found = problem(values)
          Violation.new(unbuildable(found, values)) if found
        end

        def unbuildable(found, values)
          "#{name || "a value"} can't be built: #{found}#{"." unless found.end_with?("?")}\n" \
            "Next: #{next_step(values) || "correct the code that builds it"}."
        end

        # A copy that has only what every String has. Ruby notes on a text whether it is valid and all ASCII, and the note can
        # be out of date: after `slice!`, or for "é" encoded in Big5-HKSCS. `strip` and == go by it. So the copy gets another
        # encoding for a moment, which drops the note. `-text` could give an equal text that has a wrong one.
        def plain(text)
          copy = String.new(text)
          copy.b.force_encoding(Encoding::UTF_8).force_encoding(copy.encoding).freeze
        end

        # What to do about the field that `problem` names, when there is more to say than to correct it, or nil.
        def next_step(values, fields = self.fields)
          field = fields.find { |f| !values.key?(f.name) || f.problem(values[f.name]) }
          field.next_step(values[field.name]) if field && values.key?(field.name)
        end

        # Whether a String field can hold this text: valid UTF-8, or US-ASCII, which is part of it. So every text that is
        # kept has one encoding, and Ruby can work with every character of it: many of its methods, such as `strip`, raise
        # for one that isn't valid.
        def utf8?(text)
          copy = plain(text)
          (copy.encoding == Encoding::UTF_8 || copy.encoding == Encoding::US_ASCII) && copy.valid_encoding?
        end

        private

        def pinky_keywords = %i[field]

        # Adds a field that was judged fit. Every list of fields made before is made again when it is next asked for.
        def add(field)
          own_fields << field
          Value.count_field
          attr_reader field.name
        end

        def own_fields = (@own_fields ||= [])
      end

      # Values that don't fit the fields are a bug in the code that builds them, so they raise Pinky::Violation, which a
      # bare `rescue` in that code can't swallow. A caller's input is judged by Input.judge instead, which refuses.
      def initialize(**values)
        unfit = self.class.unfit(values)
        raise unfit if unfit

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

      def field_values = self.class.fields.to_h { |f| [f.name, public_send(f.name)] }
    end
  end
end
