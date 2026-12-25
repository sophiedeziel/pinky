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

      # What is wrong with `value` for this field, as a sentence, or nil when nothing is.
      def problem(value)
        return "#{name} must be #{article} #{type_name}, got #{written(value)}" unless value.is_a?(type)
        return "#{name} must be text that Ruby can read, and #{unreadable(Value.plain(value))}" if value.is_a?(String) && !Value.readable?(value)
        return "#{name} must be an id of #{kind}, got #{written(value)}" if kind && value.kind != kind
        return "#{name} must be at least #{min}, got #{value}" if min && value < min
        return "#{name} must be at most #{max}, got #{value}" if max && value > max

        nil
      end

      # Whether `value` is a number of this field's that is past `min:` or `max:`.
      def past_limit?(value)
        return false unless type == Integer && value.is_a?(type)

        # In turn, as `problem` asks, so that the prover is asked nothing new.
        return true if !min.nil? && value < min

        !max.nil? && value > max
      end

      private

      # An id is written by its kind, since the rest of its form is internal.
      def written(value) = value.is_a?(Id) ? "an id of #{value.kind}" : value.inspect

      def unreadable(text) = text.encoding.dummy? ? "it can't read #{text.encoding}" : "this isn't valid #{text.encoding}"

      def type_name = type == Id ? "id" : type.name.downcase

      def article = type == Integer || type == Id ? "an" : "a"
    end
  end
end
