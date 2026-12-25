# frozen_string_literal: true

require_relative "../../../pinky"

module Pinky
  module Internal
    module Prover
      # Stands for a String nobody knows yet, one that Ruby can read (Value.readable?). Two unknown integers are followed:
      # its length, which is never negative, and the number of its characters (SymbolicText.number). They answer whether it
      # is equal to a known text, and whether it is blank. Whatever else depends on the characters stops the walk.
      class SymbolicText
        include Comparable
        include StandIn
        include Untranslated.methods_of(String)

        CANNOT = "compare the text with a known one, or use only its length, size, empty? or strip.empty?"
        # Before the name of the encoding, for a text that isn't equal to the same bytes in UTF-8. No UTF-8 has this byte.
        ELSEWHERE = "\xFF".b.freeze
        private_constant :CANNOT, :ELSEWHERE

        # A number for the characters of a real text. Two texts have the same one exactly when Ruby's == says that they are
        # equal: the same bytes, in the same encoding or all of them ASCII. It is negative for a blank text, one of which
        # `strip` leaves nothing.
        def self.number(text)
          text = Value.plain(text)
          bytes = text.b
          bytes = "#{ELSEWHERE}#{text.encoding.name}\0#{bytes}" unless text.encoding == Encoding::UTF_8 || text.ascii_only? || text.empty?
          number = "1#{bytes.unpack1("H*")}".to_i(16)
          text.strip.empty? ? -number : number
        end

        # The text that has this number, or nil when none has.
        def self.numbered(number)
          first, digits = number.abs.to_s(16).then { |hex| [hex[0], hex[1..].to_s] }
          return unless first == "1" && digits.length.even?

          text = [digits].pack("H*")
          if text.start_with?(ELSEWHERE)
            name, text = text.byteslice(1..).to_s.split("\0", 2)
            encoding = Encoding.list.find { |one| one.name == name }
            return unless encoding && text
          end
          text = text.dup.force_encoding(encoding || Encoding::UTF_8)
          text if Value.readable?(text) && number(text) == number
        end

        attr_reader :length
        alias size length

        def initialize(length, characters)
          @length = length
          @characters = characters
          @walk = length.pinky_walk
          freeze
        end

        def empty? = @length == 0
        # Only whether anything is left is followed. Ruby 4.0 can be told what to strip.
        def strip(*selectors) = selectors.empty? ? StrippedText.new(@length, @characters) : no_translation(:strip)
        # Every value that an app declares keeps its texts this way. The characters stay the same.
        def -@ = self

        # A text is equal to itself, and never to something that isn't a text. Ruby compares the characters of a subclass of
        # String too, whatever its own == says.
        def ==(other)
          return true if itself?(other)
          return same_as?(String.new(other)) if String === other && !(SymbolicText === other)

          other.respond_to?(:to_str) ? no_translation(:==) : false
        end
        alias === ==

        def eql?(other)
          return true if itself?(other)

          String === other ? no_translation(:eql?) : false
        end

        # To the code, it is a String.
        def class = String
        def is_a?(type) = String <= type ? true : false
        alias kind_of? is_a?
        def instance_of?(type) = is_a?(type) && String.equal?(type)

        def respond_to?(name, include_all = false)
          copying = Untranslated::COPIES.find { |copy| copy == name }
          no_translation(copying) if copying
          String.method_defined?(name) || (include_all && String.private_method_defined?(name))
        end

        # Ruby wants a real String here, so the text is lost, and the walk notes it.
        def to_s = StandIn.write(@walk, "String", :to_s, CANNOT)
        def inspect = StandIn.write(@walk, "String", :inspect, CANNOT)

        protected

        def no_translation(name) = StandIn.stop(@walk, "String", name, {}, CANNOT)

        private

        def same_as?(known)
          return empty? if known.empty?
          if outdated?(known)
            @walk.stop("a text is compared with one that was changed in place, and Ruby may still take that one for what it was",
                       next_step: "write the known text as a literal")
          end
          return false unless Value.readable?(known) # No field holds it (Field#problem).

          # One question, so that a list of known texts makes one path for each.
          @walk.yes?(Term.apply(:and, equal(@length, known.length), equal(@characters, SymbolicText.number(known))))
        end

        # Whether Ruby's note on a text is wrong (Value.plain). Its == goes by the note.
        def outdated?(known)
          fresh = Value.plain(known)
          known.valid_encoding? != fresh.valid_encoding? || known.ascii_only? != fresh.ascii_only?
        end

        def equal(integer, number) = Term.apply(:"=", term(integer), Term::Constant.new(number))
        def term(integer) = integer.__send__(:term)

        # `equal?` has no translation, since Ruby may or may not use one object for two equal texts.
        define_method(:itself?, BasicObject.instance_method(:equal?))
      end

      # What `strip` leaves of an unknown text: whether that is nothing, and no more.
      class StrippedText < SymbolicText
        # Nothing is left of a text with a negative number, nor of an empty one, whatever its number says.
        def empty? = @walk.yes?(Term.apply(:or, equal(@length, 0), Term.apply(:<, term(@characters), Term::Constant.new(0))))
        def strip(*selectors) = selectors.empty? ? self : no_translation(:strip)
        def length = no_translation(:length)
        def size = no_translation(:size)
        def frozen? = no_translation(:frozen?) # Ruby's isn't, until a value keeps it.

        protected

        def no_translation(name) = StandIn.stop(@walk, "String#strip, then String", name, {}, "ask only whether anything is left, with empty? or == \"\"")

        private

        def same_as?(known) = known.empty? ? empty? : no_translation(:==)
      end

      # String's own methods that answer "no" for what stands for a text, without asking it. See IntegerMeetsSymbolic.
      module StringMeetsSymbolic
        def eql?(other) = SymbolicText === other ? other.eql?(self) : super
        # escape: without this, equal? answers "no" for an unknown text, as in IntegerMeetsSymbolic.
        def equal?(other) = SymbolicText === other ? other.equal?(self) : super # steep:ignore UnexpectedSuper

        # `String === x`, which `case` and pattern matching use.
        module Type
          # A plain String is no instance of a subclass, and every value is a plain one (Value#initialize).
          # escape: without this, `case x when String` answers "no" for an unknown text, as in IntegerMeetsSymbolic.
          def ===(other) = super || (equal?(String) && SymbolicText === other) # steep:ignore UnexpectedSuper
        end
      end

      # A value that unknown values put past a limit. Its message is written only when it is read, since it says the number:
      # writing it here would look like the app putting an unknown value into words (Walk#written).
      class UnknownPastLimit < PastLimit
        def initialize(of:, field:, &words)
          super(of:, field:)
          @words = words
        end

        def to_s = @words.call
      end

      # What stands for a text is plain already, and stands only for one that Ruby can read.
      module ValueMeetsSymbolic
        # escape: as for plain, below.
        def readable?(text) = SymbolicText === text || super # steep:ignore UnexpectedSuper

        # escape: every value copies its texts, and what stands for one can't be copied, so the proof needs it kept as it is.
        # To the app's code it is a String.
        def plain(text) = SymbolicText === text ? (_ = text) : super # steep:ignore UnexpectedSuper

        # In a check, a value that a limit refuses says which field's, so that the proof can tell it from the other ways a
        # state can't be built.
        def unfit(values)
          # escape: as for plain.
          field = past_limit(values) or return super # steep:ignore UnexpectedSuper
          words = -> { unbuildable(problem(values).to_s) }
          # escape: only Value's classes are given this module, which Steep doesn't follow.
          of = _ = self
          return UnknownPastLimit.new(of:, field:, &words) if values.each_value.any? { |value| StandIn === value }

          PastLimit.new(words.call, of:, field:)
        end

        private

        # The name of the field whose limit these values pass, when that is what `problem` says of them, or nil. It puts
        # no value into words.
        def past_limit(values)
          fields.each do |field|
            return unless values.key?(field.name)

            value = values[field.name]
            return field.name if field.type == Integer && Integer === value && outside?(field, value)
            return if field.problem(value)
          end
          nil
        end

        # One limit after the other, as Field#problem asks, so that the prover is asked nothing new.
        def outside?(field, value)
          min = field.min
          max = field.max
          return true if min && value < min

          max ? value > max : false
        end
      end

      Value.singleton_class.prepend(ValueMeetsSymbolic)
      String.prepend(StringMeetsSymbolic)
      String.singleton_class.prepend(StringMeetsSymbolic::Type)
    end
  end
end
