# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Finds the guard that no text the search tries gets past (#143). It asks the guard itself, with each of those texts,
      # and counts only one that answers from a single String field: what it says of a text then holds in every state and
      # with every other input, so no bound could change it.
      #
      # A limit: a class test on the state, `case state when Item`, sends the stand-in nothing, so such a guard can be
      # named although another state would get the text past it.
      class TriedTexts
        # A guard, its operation, and the String field whose every tried text it refuses.
        Refused = Data.define(:operation, :guard, :field)

        # `refused` are the [operation, guard] of the search's coverage: a guard that refused no call stopped none.
        # `vacuity` gives each guard a limited time.
        def initialize(texts, refused, vacuity)
          @texts = texts
          @refused = refused
          @vacuity = vacuity
          @fields = Hash.new
        end

        # The first guard of an operation or a flow that lets no tried text through, or nil. With `silent`, only among the
        # guards that a call meets before that one.
        def stopping(called, silent = nil)
          # escape: an empty set doesn't say what it will hold.
          answered = Set[] #: Set[Symbol]
          parts_of(called).each do |part|
            operation = part.operation
            operation.guards.each do |guard|
              return if guard.equal?(silent)

              field = refused_field(operation, guard)
              # A text that an earlier part answers isn't one the search chose.
              return Refused.new(operation:, guard:, field:) if field && !answered.include?(part.ours(field.name))
            end
            answered.merge(part.answers)
          end
          nil
        end

        # The operations that a call meets, in order: its own, or a flow's parts.
        def parts_of(called)
          return called.parts if called < Flow

          # escape: Steep doesn't narrow the union by the comparison here.
          [Part.new(operation: _ = called, renames: {})]
        end

        private

        def refused_field(operation, guard)
          return unless @refused.include?([operation, guard])
          return @fields[[operation, guard]] if @fields.key?([operation, guard])

          # An earlier guard may have kept a text from this one, which may then loop for ever on it.
          fields = operation.input.fields
          found = @vacuity.in_guard_time do
            fields.find_index { |field| field.type == String && @texts.all? { |text| refuses?(operation, guard, field, text) } }
          end
          @fields[[operation, guard]] = found && fields[found]
        end

        # Whether the guard says no to this text, having read it and nothing else.
        def refuses?(operation, guard, field, text)
          input = Only.new(field.name, text)
          given = operation.verb == :creates ? [input] : [Only.new(nil, nil), input]
          held = catch(Only) { Current.judging { guard.holds?(*given) } }
          held == false && Only.read?(input) && given.none? { |one| Only.strayed?(one) }
        rescue Violation, Run::Failure, NoMemoryError, SystemStackError
          false
        end

        # Stands for an input of which only one field may be read, or for a state, of which nothing may: reading anything
        # else ends the guard, with no answer.
        class Only < BasicObject
          # Else they would answer without being seen.
          %i[== != ! equal? instance_eval instance_exec].each { |name| undef_method name }

          def self.read?(only) = only.__send__(:__read)

          # The guard may go on after the throw, from an `ensure`.
          def self.strayed?(only) = only.__send__(:__strayed)

          def initialize(name, value)
            @name = name
            @value = value
            @read = false
            @strayed = false
          end

          private

          def __read = @read
          def __strayed = @strayed

          def method_missing(name, *)
            unless name == @name
              @strayed = true
              ::Kernel.throw(Only)
            end

            @read = true
            @value
          end
        end
      end
    end
  end
end
