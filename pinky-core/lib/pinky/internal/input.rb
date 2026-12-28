# frozen_string_literal: true

module Pinky
  module Internal
    # The values a caller passes to an operation (RFC 0004). Input that doesn't fit is refused, never raised.
    class Input < Value
      REFUSED_NEXT = "Correct the input, and call again."

      def self.field(name, ...)
        Names.check_input(name)
        super
      end

      # The input made of `values`, or the refusal `:invalid_input` that says what is wrong with them (RFC 0008).
      def self.judge(values)
        found = problem(values)
        found ? refusal(found, next_step(values)) : new(**values)
      end

      def self.refusal(problem, step = nil)
        Refusal.new(code: :invalid_input, message: problem, next: step ? "#{step.sub(/\A./, &:upcase)}, and call again." : REFUSED_NEXT)
      end

      # A new class for the input of `owner`, such as an operation. Its name is what Ruby writes in an error, such as one
      # for a misspelled field: "an instance of the input of Tasks::AddTask".
      def self.for(owner)
        # escape: Ruby's own signature of Class.new doesn't say that the class is under Input.
        input = (_ = Class.new(Input)) #: singleton(Input)
        input.set_temporary_name("the input of #{owner.name}") if owner.name
        input
      end

      # An input made of fields declared elsewhere, such as a flow's, which are its parts' (RFC 0008, "The DSL").
      def self.of(owner, fields)
        input = self.for(owner)
        fields.each { |field| input.adopt(field) }
        input
      end

      # Adds a field that was judged fit where it was declared.
      def self.adopt(field)
        own_fields << field
        attr_reader field.name
      end
    end

    # `input { field … }`, for a class that takes input, such as an operation.
    module Inputs
      # With a block, declares the input's fields. Without one, returns the input class, which has no field until
      # some are declared.
      def input(&fields)
        declared = @input ||= Input.for(self)
        declared.class_eval(&fields) if fields
        declared
      end
    end
  end
end
