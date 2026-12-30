# frozen_string_literal: true

require_relative "../../../pinky"
require_relative "../spaces"

module Pinky
  module Internal
    module Prover
      # Stands for a String nobody knows yet, one that a field can hold (Value.utf8?). Two unknown integers are followed:
      # its length, which is never negative, and the number of its characters (SymbolicText.number). They answer whether it
      # is equal to a known text or to another unknown one, and whether it is blank: to `strip`, to Spaces::ONLY, or to both, one after the other. Whatever
      # else depends on the characters stops the walk.
      class SymbolicText
        include Comparable
        include StandIn
        include Untranslated.methods_of(String)

        CANNOT = "compare the text with another one, or use only its length, size, empty?, strip.empty? or match?(/\\A[[:space:]]*\\z/)"
        private_constant :CANNOT

        # A number for the characters of a real text, one that a field can hold or that is all ASCII. Two such texts have the
        # same one exactly when Ruby's == says that they are equal: when they have the same bytes. It is negative for a text of
        # which `strip` leaves nothing. Its size, divided by 3, leaves 2 for a text that Spaces::ONLY matches, and 1 for one that it
        # matches only after `strip`, which takes the NUL, unlike that pattern, and leaves U+00A0, unlike it again.
        # Any other text raises, since its characters can't be read or its number would say something else.
        def self.number(text)
          text = Value.plain(text)
          unless Value.utf8?(text) || text.ascii_only?
            Internal.misdeclared "the prover has no number for #{text.inspect}, in #{text.encoding}", "give it a text in UTF-8."
          end
          spaces = if text.match?(Spaces::ONLY) then 2
                   elsif text.strip.match?(Spaces::ONLY) then 1
                   else 0
                   end
          number = "1#{text.b.unpack1("H*")}".to_i(16) * 3 + spaces
          text.strip.empty? ? -number : number
        end

        # What match? asks, below. On the class, so that what stands for a text has no method that a String lacks: `send`
        # reaches the private ones too.
        def self.spaces?(pattern)
          # Nothing is called on the pattern, since String#match? calls nothing on it: whatever a subclass or the object itself
          # defines would run here and not there. Ruby's own ==, which has no file, is asked of Spaces::ONLY instead. It reads
          # the source, the flags that change what matches, and the encoding. /n passes it, and matches the same. A time limit
          # isn't read, so a match that runs out of one is not foreseen.
          Regexp === pattern && Regexp.instance_method(:==).source_location.nil? && Spaces::ONLY == pattern
        end

        # Whether the size of the number of the characters leaves this much (SymbolicText.number).
        def self.leaves(characters, left)
          rest = Term.apply(:mod, Term.apply(:abs, characters), Term::Constant.new(3))
          Term.apply(:"=", rest, Term::Constant.new(left))
        end

        # Whether `strip` leaves nothing of the text that has this number.
        def self.stripped_away(characters) = Term.apply(:<, characters, Term::Constant.new(0))

        # Whether two texts are equal, by their lengths and the numbers of their characters. The number of an empty text says
        # nothing, so two empty ones are equal whatever theirs are.
        def self.same(length, characters, other_length, other_characters)
          empty = Term.apply(:"=", length, Term::Constant.new(0))
          Term.apply(:and, Term.apply(:"=", length, other_length), Term.apply(:or, empty, Term.apply(:"=", characters, other_characters)))
        end

        # The text that has this number, or nil when none has.
        def self.numbered(number)
          first, digits = (number.abs / 3).to_s(16).then { |hex| [hex[0], hex[1..].to_s] }
          return unless first == "1" && digits.length.even?

          text = [digits].pack("H*").force_encoding(Encoding::UTF_8)
          text if Value.utf8?(text) && number(text) == number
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
        # Ruby's match? asks nothing of the pattern, so only what Ruby itself reads of it counts. A pattern with flags, or
        # with an encoding of its own, can match other texts.
        # It takes any number of arguments, so that Ruby never raises for this signature: its error would not say what
        # String's says, and the app's code can read it.
        def match?(*args)
          return no_translation(:match?) unless args.size == 1 && SymbolicText.spaces?(args.fetch(0))

          # An empty text matches, whatever its number says.
          @walk.yes?(Term.apply(:or, equal(@length, 0), SymbolicText.leaves(term(@characters), 2)))
        end

        # Every value that an app declares keeps its texts this way. The characters stay the same.
        def -@ = self

        # A text is equal to itself, and never to something that isn't a text. Ruby compares the characters of a subclass of
        # String too, whatever its own == says.
        def ==(other)
          return true if itself?(other)
          return same_text?(other) if SymbolicText === other
          return same_as?(String.new(other)) if String === other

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

        # Pinky's own name, as no String has it.
        def pinky_characters = @characters

        private

        # What `strip` leaves of the other one isn't known, and it says so itself.
        def same_text?(other)
          @walk.kept unless @walk.equal?(other.pinky_walk)
          return other == self if StrippedText === other

          @walk.yes?(SymbolicText.same(term(@length), term(@characters), term(other.length), term(other.pinky_characters)))
        end

        def same_as?(known)
          return empty? if known.empty?
          if outdated?(known)
            @walk.stop("a text is compared with one that was changed in place, and Ruby may still take that one for what it was",
                       next_step: "write the known text as a literal")
          end
          # No field holds another one (Field#problem), and Ruby finds it equal to none that does, unless it is all ASCII.
          return false unless Value.utf8?(known) || Value.plain(known).ascii_only?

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

      # What `strip` leaves of an unknown text: whether that is nothing, or only spaces, and no more.
      class StrippedText < SymbolicText
        # Nothing is left of a text with a negative number, nor of an empty one, whatever its number says.
        def empty? = @walk.yes?(Term.apply(:or, equal(@length, 0), SymbolicText.stripped_away(term(@characters))))
        def strip(*selectors) = selectors.empty? ? self : no_translation(:strip)

        def match?(*args)
          return no_translation(:match?) unless args.size == 1 && SymbolicText.spaces?(args.fetch(0))

          # Only spaces are left when nothing is, when the whole text is spaces, or when it is spaces that `strip` leaves
          # between NULs, which takes at least two characters.
          between = Term.apply(:and, SymbolicText.leaves(term(@characters), 1), Term.apply(:<=, Term::Constant.new(2), term(@length)))
          @walk.yes?(Term.apply(:or, equal(@length, 0), SymbolicText.stripped_away(term(@characters)),
                                SymbolicText.leaves(term(@characters), 2), between))
        end

        def length = no_translation(:length)
        def size = no_translation(:size)
        def frozen? = no_translation(:frozen?) # Ruby's isn't, until a value keeps it.

        protected

        def no_translation(name) = StandIn.stop(@walk, "String#strip, then String", name, {}, "ask only whether anything is left, with empty?, == \"\" or match?(/\\A[[:space:]]*\\z/)")

        private

        def same_as?(known) = known.empty? ? empty? : no_translation(:==)
        def same_text?(_other) = no_translation(:==)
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

      # What stands for a text is plain already, and stands only for one that a field can hold.
      module ValueMeetsSymbolic
        # escape: as for plain, below.
        def utf8?(text) = SymbolicText === text || super # steep:ignore UnexpectedSuper

        # escape: every value copies its texts, and what stands for one can't be copied, so the proof needs it kept as it is.
        # To the app's code it is a String.
        def plain(text) = SymbolicText === text ? (_ = text) : super # steep:ignore UnexpectedSuper
      end

      Value.singleton_class.prepend(ValueMeetsSymbolic)
      String.prepend(StringMeetsSymbolic)
      String.singleton_class.prepend(StringMeetsSymbolic::Type)
    end
  end
end
