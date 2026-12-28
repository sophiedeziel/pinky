# frozen_string_literal: true

require_relative "../../id"

module Pinky
  module Internal
    module Prover
      # Stands for the id of some aggregate. An id can only be stored, passed and compared (RFC 0008), so an unknown
      # integer is enough: two ids are the same when their integers are.
      class SymbolicId < Id
        include StandIn
        include Untranslated.methods_of(Id)

        CANNOT = "only store an id, pass it, or compare it with =="
        private_constant :CANNOT
        public_class_method :new

        def initialize(number)
          @number = number
          @walk = number.pinky_walk
          freeze
        end

        def ==(other)
          return @number == other.number if SymbolicId === other

          Id === other ? no_translation(:==) : false
        end
        alias eql? ==
        alias === ==

        # To the code, it is an id like the others.
        def class = Id
        def is_a?(type) = Id <= type ? true : false
        alias kind_of? is_a?
        def instance_of?(type) = is_a?(type) && Id.equal?(type)

        def respond_to?(name, include_all = false)
          copying = Untranslated::COPIES.find { |copy| copy == name }
          no_translation(copying) if copying
          Id.method_defined?(name) || (include_all && Id.private_method_defined?(name))
        end

        def to_s = StandIn.write(@walk, "Pinky::Id", :to_s, CANNOT)
        def inspect = StandIn.write(@walk, "Pinky::Id", :inspect, CANNOT)

        protected

        attr_reader :number

        def no_translation(name) = StandIn.stop(@walk, "Pinky::Id", name, {}, CANNOT)
      end

      # An id's own method that answers "no" for what stands for an id, without asking it. See IntegerMeetsSymbolic.
      module IdMeetsSymbolic
        # escape: without this, equal? answers "no" for an unknown id, as in IntegerMeetsSymbolic.
        def equal?(other) = SymbolicId === other ? other.equal?(self) : super # steep:ignore UnexpectedSuper
      end

      Id.prepend(IdMeetsSymbolic)
    end
  end
end
