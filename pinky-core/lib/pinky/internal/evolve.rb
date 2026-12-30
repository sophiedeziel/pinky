# frozen_string_literal: true

module Pinky
  module Internal
    # What each event does to an aggregate's state: one line per event (RFC 0004). It is pure, and the only place where
    # a state changes. Production, the checker and the prover all go through `apply`.
    class Evolve
      include Keywords

      # One line of the table. A line with no `change` leaves the fields as they are.
      Line = Data.define(:event, :creation, :change)

      def initialize(aggregate)
        @aggregate = aggregate
        @lines = {}
        @blank = ::Class.instance_method(:allocate).bind(aggregate) # Ruby's own, whatever the app defines
      end

      # The event an aggregate starts with. The block makes the first state from it.
      def creates(event, &change)
        unless change
          Internal.misdeclared "creates(#{event}) needs a block that makes the first state",
                               "add { |event| new(…) }."
        end

        add Line.new(event:, creation: true, change:)
      end

      # An event of an aggregate that exists. The block makes the next state from the state and the event.
      def on(event, &change) = add(Line.new(event:, creation: false, change:))

      # What an error calls it.
      def to_s = "the evolve of #{@aggregate}"

      # The lines as declared, in order.
      def lines = @lines.values

      # The state after `event`. Raises Pinky::Violation when the table can't follow it: a bug in the app, whether a call
      # is running or an event stream is replayed. The state before is nil when the aggregate doesn't exist yet.
      def apply(state, event)
        line = @lines[event.class] or
          fail_with "#{@aggregate} has no line for #{event.class}", "add creates(#{event.class}) or on(#{event.class}) to its evolve."
        if line.creation && state
          fail_with "#{event.class} creates #{@aggregate}, which exists already", "use it as the first event only."
        elsif !line.creation && state.nil?
          fail_with "#{event.class} happened before #{@aggregate} was created", "start with an event that evolve creates it from."
        end

        whole(move(state, change(line, state, event), event), event)
      end

      # The state that `events` lead to, in order, or nil when there are none.
      def fold(events, from: nil) = events.reduce(from) { |state, event| apply(state, event) }

      private

      def _pinky_keywords = %i[creates on]

      def add(line)
        event = line.event
        unless event.is_a?(Class) && event < Event
          Internal.misdeclared "evolve has a line for a class under Pinky::Event, got #{event.inspect}",
                               "name an event's class."
        end
        if @lines.key?(event)
          Internal.misdeclared "#{event} has two lines in evolve",
                               "keep one: an event does one thing. If it does two, make two events."
        end

        @lines[event] = line
      end

      # A block runs with the aggregate's class as self, so that `new` makes a state.
      def change(line, state, event)
        block = line.change
        return state if state && !block

        # escape: Ruby's own signature of class_exec wants a block written for this self, and this one comes from the app.
        after = @aggregate.class_exec(*[state, event].compact, &(_ = block))
        return after if after.instance_of?(@aggregate)

        fail_with "evolve must give a #{@aggregate} for #{line.event}, got #{after.inspect}", "end the block with new(…) or with(…)."
      end

      # A state has its fields and its status, and nothing else. A changed copy could have more, or a value that doesn't
      # fit, which no rule and no proof would know of.
      def whole(state, event)
        fields = @aggregate.fields
        variables = variables(fields)
        extra = state.instance_variables.find { |variable| !variables.value?(variable) }
        problem = "#{extra.name.delete_prefix("@")} isn't a field" if extra
        problem ||= "it has methods of its own" if state.singleton_methods.any?
        values = fields.to_h { |field| [field.name, state.instance_variable_get(variables.fetch(field.name))] }
        step = @aggregate.next_step(values) unless problem
        problem ||= fields.filter_map { |field| field.problem(values[field.name]) }.first
        return copy(state, variables.values) unless problem

        step ||= "end the block with new(…) or with(…), and declare every value as a field"
        fail_with "evolve gave a #{@aggregate} that can't be, for #{event.class}: #{problem}", "#{step}."
      end

      # The same values in a new object, which leaves behind what else was put on the old one, such as a module it was
      # extended with. `dup` would run the app's own code after the values were checked. A text is made plain again, since a
      # changed copy can have been given another.
      def copy(state, variables)
        copied = @blank.call
        variables.each do |variable|
          value = state.instance_variable_get(variable)
          copied.instance_variable_set(variable, value.is_a?(String) ? Value.plain(value) : value)
        end
        copied.freeze
      end

      # The instance variable of each field and of the status, by its name. Kept, since this runs for every event, until the
      # aggregate has other fields or another machine: `fields` is the same frozen list until then. It is kept in one write,
      # so another thread sees all of it or nothing.
      def variables(fields)
        machine = @aggregate.machine
        of, with, kept = @variables
        return kept if kept && fields.equal?(of) && machine.equal?(with)

        names = [*fields.map(&:name), machine&.name].compact
        variables = names.to_h { |name| [name, :"@#{name}"] }.freeze
        # escape: Steep takes a frozen list of three for a list of any length.
        kept = [fields, machine, variables] #: [Array[Field], Machine?, Hash[Symbol, Symbol]]
        @variables = kept.freeze
        variables
      end

      # The machine alone writes the status, whatever the block did.
      def move(before, after, event)
        machine = @aggregate.machine or return after

        machine.put(after, machine.after(machine.status_of(before), event.class))
      end

      def fail_with(problem, next_step) = raise(Violation, "#{problem}.\nNext: #{next_step}")
    end
  end
end
