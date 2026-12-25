# frozen_string_literal: true

require_relative "../../id"

module Pinky
  module Internal
    module Prover
      # Stands for the id of some aggregate. An id can only be stored, passed and compared (RFC 0008), so an unknown
      # integer is enough: two ids are the same when their integers are.
      class SymbolicId < Id
        include Untranslated.methods_of(Id)

        CANNOT = "only store an id, pass it, or compare it with =="
        private_constant :CANNOT
        public_class_method :new

        def initialize(number)
          @number = number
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
        def instance_of?(type) = Id.equal?(type)

        def respond_to?(name, include_all = false)
          copying = Untranslated::COPIES.find { |copy| copy == name }
          no_translation(copying) if copying
          Id.method_defined?(name) || (include_all && Id.private_method_defined?(name))
        end

        def to_s = write(:to_s)
        def inspect = write(:inspect)

        def no_translation(name) = @number.stop("Pinky::Id", name, {}, CANNOT)

        protected

        attr_reader :number

        private

        def write(name)
          @number.note_written("Pinky::Id", name, CANNOT)
          "an unknown id"
        end
      end
    end
  end
end
