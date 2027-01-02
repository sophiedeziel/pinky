# frozen_string_literal: true

module Pinky
  module Internal
    # One named value as declared: its name, its type and, for an Integer, its limits. Both limits are inclusive.
    # An operation's own id also has a kind, its aggregate; an app can't declare one (RFC 0008, "Types").
    # The declaration is plain data, so that the checker and the prover can read it as well as the runtime.
    class Field < Data.define(:name, :type, :min, :max, :kind)
      # The types of v0.1.0 (RFC 0008, "Types"). An Integer is a Ruby Integer: never a Float, and never true or false.
      TYPES = [Integer, String, Id].freeze

      # The id that an operation on `aggregate` takes. It refuses an id of another kind.
      def self.own_id(aggregate) = new(name: Names.id_of(aggregate), type: Id, min: nil, max: nil, kind: aggregate)

      def self.declare(name, type, min: nil, max: nil)
        unless name.is_a?(Symbol)
          Internal.misdeclared "a field's name is a Symbol, got #{name.inspect}",
                               "write field :name, Type."
        end
        unless TYPES.include?(type)
          Internal.misdeclared "#{name}: the type must be one of #{TYPES.join(", ")}, got #{type.inspect}",
                               "use one of these types."
        end

        unless type == Integer || (min.nil? && max.nil?)
          Internal.misdeclared "#{name}: only an Integer field has limits",
                               "remove min: and max:."
        end
        [min, max].compact.each do |limit|
          unless limit.is_a?(Integer)
            Internal.misdeclared "#{name}: a limit is an Integer, got #{limit.inspect}",
                                 "write a whole number, or remove the limit."
          end
        end
        if min && max && min > max
          Internal.misdeclared "#{name}: min #{min} is above max #{max}",
                               "swap them, or correct one."
        end

        new(name:, type:, min:, max:, kind: nil)
      end

      # What a module says of it to a caller (RFC 0020). An aggregate's class is private to its module, so its name is text.
      def to_caller
        # escape: from its first value, Steep takes this for a hash whose values are all types.
        said = { type: } #: Pinky::BoundedContext::input
        said[:of] = kind.name if kind
        said[:min] = min if min
        said[:max] = max if max
        said.freeze
      end

      # What is wrong with `value` for this field, or nil when nothing is. It puts nothing into words, so that the prover can
      # ask it of an unknown value.
      def wrong(value)
        return :type unless value.is_a?(type)
        return :encoding if value.is_a?(String) && !Value.utf8?(value)
        return :kind if kind && value.kind != kind
        return :min if min && value < min

        :max if max && value > max
      end

      # The same as a sentence, or nil.
      def problem(value)
        case wrong(value)
        when :type then "#{name} must be #{article} #{type_name}, got #{written(value)}"
        when :encoding then "#{name} must be UTF-8 text, and #{not_utf8(Value.plain(value))}"
        when :kind then "#{name} must be an id of #{kind}, got #{written(value)}"
        when :min then "#{name} must be at least #{min}, got #{value}"
        when :max then "#{name} must be at most #{max}, got #{value}"
        end
      end

      # What to do about a text that isn't UTF-8, or nil for any other value.
      def next_step(value)
        return unless type == String && value.is_a?(String) && !Value.utf8?(value)

        "encode #{name} as UTF-8 first, #{how_to_encode(Value.plain(value))}"
      end

      private

      # An id is written by its kind, since the rest of its form is internal.
      def written(value) = value.is_a?(Id) ? "an id of #{value.kind}" : value.inspect

      # Advice that works on this text: `encode` raises when Ruby can't tell what the bytes are.
      def how_to_encode(text)
        return 'for example with text.encode("UTF-8")' if encodes?(text)
        # Ruby calls bytes read from a socket binary, and those read under the C locale US-ASCII.
        unnamed = text.encoding == Encoding::BINARY || text.encoding == Encoding::US_ASCII
        return 'with text.dup.force_encoding("UTF-8"), as its bytes are UTF-8 already' if unnamed && Value.utf8?(text.dup.force_encoding(Encoding::UTF_8))

        'from the encoding its bytes are really in: for Latin-1, text.dup.force_encoding("ISO-8859-1").encode("UTF-8")'
      end

      def encodes?(text)
        text.encode(Encoding::UTF_8).valid_encoding?
      rescue EncodingError, Encoding::ConverterNotFoundError
        false
      end

      def not_utf8(text) = utf8_or_ascii?(text) ? "this isn't valid #{text.encoding.name}" : "this text is #{text.encoding.name}"

      def utf8_or_ascii?(text) = text.encoding == Encoding::UTF_8 || text.encoding == Encoding::US_ASCII

      def type_name = type == Id ? "id" : type.name.downcase

      def article = type == Integer || type == Id ? "an" : "a"
    end
  end
end
