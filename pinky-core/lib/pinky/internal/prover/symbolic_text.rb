# frozen_string_literal: true

require_relative "../../../pinky"

module Pinky
  module Internal
    module Prover
      # Stands for a String nobody knows yet. Only its length is followed, as an unknown integer that is never negative.
      # Whatever depends on the characters stops the walk.
      class SymbolicText
        include Comparable
        include StandIn
        include Untranslated.methods_of(String)

        CANNOT = "use only the text's length, size or empty?"
        private_constant :CANNOT

        attr_reader :length
        alias size length

        def initialize(length)
          @length = length
          @walk = length.pinky_walk
          freeze
        end

        def empty? = @length == 0
        # Every value that an app declares keeps its texts this way. The characters stay the same.
        def -@ = self

        # A text is equal to itself, and never to something that isn't a text.
        def ==(other)
          return true if itself?(other)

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

        # `equal?` has no translation, since Ruby may or may not use one object for two equal texts.
        define_method(:itself?, BasicObject.instance_method(:equal?))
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

      # What stands for a text is plain already.
      module ValueMeetsSymbolic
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
