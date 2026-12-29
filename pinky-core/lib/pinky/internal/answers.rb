# frozen_string_literal: true

module Pinky
  module Internal
    # `answers :one, two: Integer`, for a class that answers, such as an operation or a listing. For a read and a listing
    # it means the same (RFC 0008, "The DSL"): a name alone is a field of the aggregate, and a name with a type is a
    # method of the aggregate. An operation that creates or changes answers fields of its events instead.
    module Answers
      # Declares what the call answers. Without any, returns those declared, as a hash of names to a typed
      # Internal::Field, or nil for a name alone. The declaration is plain data, for the checker and the generator of
      # signatures (RFC 0010) as well as the runtime.
      def answers(*names, **computed)
        return (@answers || {}).freeze if names.empty? && computed.empty?
        if @answers
          Internal.misdeclared "#{self} has two answers lines",
                               "name every value in one."
        end

        unless names.all?(Symbol) && (names + computed.keys).uniq!.nil?
          Internal.misdeclared "#{self} answers with names, each a Symbol given once",
                               "write answers :one, two: Integer."
        end
        typed = computed.to_h { |name, type| [name, Field.declare(name, type)] }
        @answers = names.to_h { |name| [name, nil] }.merge(typed).freeze
      end

      # Raises ArgumentError unless `reader`, a read or a listing of `aggregate`, answers something it has.
      def self.check(reader, aggregate, answers)
        Internal.misdeclared "#{reader} reads and answers nothing", "add answers, with the fields to show." if answers.empty?

        answers.each do |name, typed|
          if typed
            next if aggregate.method_defined?(name)

            Internal.misdeclared "#{reader} answers #{name}, which #{aggregate} has no method for", "define it on the aggregate."
          else
            known = aggregate.fields.map(&:name) + [aggregate.machine&.name].compact
            next if known.include?(name)

            # The same suggestion as for a misspelled input (RFC 0008, "Calling an app").
            meant = Names.closest(name, known)
            computed = "a method computes it, write its type: #{name}: Integer."
            Internal.misdeclared "#{reader} answers #{name}, which is not a field of #{aggregate}",
                                 meant ? "did you mean #{meant}? If #{computed}" : "if #{computed}"
          end
        end
      end

      # What `reader` answers about one state. Raises Pinky::Violation when a method gives a value of another type.
      def self.read(reader, state, answers)
        answers.to_h do |name, typed|
          value = state.public_send(name)
          problem = typed&.problem(value)
          if problem
            raise Violation, "#{reader} answered wrongly: #{problem}.\n" \
                             "Next: #{typed&.next_step(value) || "correct the method or the type in answers"}."
          end

          [name, value]
        end
      end
    end
  end
end
