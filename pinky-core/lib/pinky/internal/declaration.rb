# frozen_string_literal: true

module Pinky
  module Internal
    # Whether an operation is declared whole. Its lines may come in any order, so they are compared with each other only
    # once it is used.
    class Declaration
      def self.check(operation) = new(operation).check

      def initialize(operation)
        @operation = operation
      end

      # Raises ArgumentError at the first thing that is missing or doesn't fit.
      def check
        fail_with "doesn't say what it acts on", "add creates, changes or reads, with the aggregate." unless @operation.verb

        machine = aggregate.machine
        check_machine(machine) if machine
        check_input
        @operation.verb == :reads ? check_read : check_events
        check_blocks
      end

      private

      def aggregate = @operation.aggregate

      # The machine and evolve name the same events, and agree on which ones create.
      def check_machine(machine)
        creating = aggregate.evolve.lines.to_h { |line| [line.event, line.creation] }
        (creating.keys - machine.moves.map(&:event)).each do |event|
          misfit "evolves on #{event}, which its machine has no line for", "add on #{event} to the machine."
        end
        machine.moves.each { |move| check_move(machine, move, creating) }
      end

      def check_move(machine, move, creating)
        event = move.event
        if !creating.key?(event)
          misfit "has a machine with #{event}, which its evolve has no line for", "add one, even with no block."
        elsif creating[event] && move.from
          misfit "is created by #{event}, which its machine takes from #{move.from}", "remove from:."
        elsif !creating[event] && move.from.nil?
          misfit "exists before #{event}, which has no from: in its machine", "add from:, with the status it happens in."
        elsif move.from && machine.moves.none? { |other| other.to == move.from }
          misfit "is never #{move.from}: no event leads there", "correct the status, or add to: #{move.from.inspect} to an event."
        end
      end

      def misfit(problem, next_step) = Internal.misdeclared("#{aggregate} #{problem}", next_step)

      def check_input
        id = @operation.id_name
        return if @operation.input.fields.none? { |field| field.name == id }

        fail_with "declares the input #{id}, which is the id of its own #{aggregate}", "remove the field: Pinky adds the id."
      end

      def check_read
        fail_with "reads, so it emits nothing", "remove emits, or use changes." if @operation.emits.any?
        fail_with "reads, so it decides nothing", "remove decide, or use changes." if decides?
        fail_with "reads, so nothing differs after it", "remove ensures, or use changes." if @operation.postconditions.any?
        fail_with "reads and answers nothing", "add answers, with the fields to show." if @operation.answers.empty?

        @operation.answers.each do |name, typed|
          if typed
            next if aggregate.method_defined?(name)

            fail_with "answers #{name}, which #{aggregate} has no method for", "define it on the aggregate."
          elsif aggregate.fields.none? { |field| field.name == name } && aggregate.machine&.name != name
            fail_with "answers #{name}, which is not a field of #{aggregate}", "if a method computes it, write its type: #{name}: Integer."
          end
        end
      end

      def check_events
        fail_with "names no event", "add emits, with every event decide may give." if @operation.emits.empty?
        fail_with "has no decide", "define decide, which gives the events that happen." unless decides?

        lines = @operation.emits.map do |event|
          aggregate.evolve.lines.find { |line| line.event == event } or
            fail_with "emits #{event}, which #{aggregate} has no line for", "add one to its evolve."
        end
        check_creation(lines)
        check_decide
        check_event_answers
      end

      def check_creation(lines)
        creation = lines.find(&:creation)
        if @operation.verb == :creates && !creation
          fail_with "creates #{aggregate}, but emits no event that does", "emit one that its evolve has a creates line for."
        elsif @operation.verb == :changes && creation
          fail_with "changes #{aggregate}, but #{creation.event} creates one", "use creates, or emit another event."
        end
      end

      # `decide` always gets the same values, even when there is no input to read.
      def check_decide
        given = @operation.verb == :creates ? %w[input] : [Names.words(aggregate).tr(" ", "_"), "input"]
        kinds = @operation.instance_method(:decide).parameters.map(&:first)
        required = kinds.count(:req)
        most = kinds.include?(:rest) ? given.size : required + kinds.count(:opt)
        return if given.size.between?(required, most) && !kinds.include?(:keyreq)

        fail_with "has a decide that can't take (#{given.join(", ")})",
                  "write def decide(#{given.join(", ")}), even when it uses only some of them."
      end

      def check_event_answers
        @operation.answers.each do |name, typed|
          fail_with "answers #{name} with a type", "name a field of its events, without a type." if typed
          fail_with "answers #{name}, which it does already", "remove it from answers." if name == @operation.id_name

          types = @operation.emits.flat_map(&:fields).select { |field| field.name == name }.map(&:type).uniq
          next if types.one?

          if types.empty?
            fail_with "answers #{name}, which is not a field of any event it emits", "add the field to the event that decides it."
          else
            fail_with "answers #{name}, which has several types in its events", "give it one type, or two names."
          end
        end
      end

      # A block that asks for more than it is given would silently get nil, or the input in place of a state.
      def check_blocks
        states = @operation.verb == :creates ? 0 : 1
        check_parameters(@operation.guards, states + 1)
        check_parameters(@operation.postconditions, states + 2)
      end

      def check_parameters(conditions, given)
        conditions.each do |condition|
          next if condition.condition.parameters.count { |kind, _| %i[req opt].include?(kind) } <= given

          fail_with "gives #{given} values to the block of #{condition.sentence.inspect}, which asks for more",
                    "an operation that creates has no state before, so its blocks aren't given one."
        end
      end

      def decides? = @operation.method_defined?(:decide) || @operation.private_method_defined?(:decide)

      def fail_with(problem, next_step) = Internal.misdeclared("#{@operation} #{problem}", next_step)
    end
  end
end
