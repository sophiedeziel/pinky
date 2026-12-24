# frozen_string_literal: true

module Pinky
  module Internal
    # A rule about an aggregate's status: which events may happen in which status, and where each one leads (RFC 0004).
    # It alone writes the status. The status guards are derived from it.
    class Machine
      # One line. `from` is nil for an event that creates, and `to` is nil when the status stays as it is.
      Move = Data.define(:event, :from, :to)

      # `name` is what the state calls its status. The rest is as on any Rule.
      attr_reader :name, :refusal, :next, :accept, :because, :moves

      def initialize(name, refusal: nil, next: nil, accept: nil, because: nil)
        Internal.misdeclared "a machine's name is a Symbol, got #{name.inspect}", "write machine :status." unless name.is_a?(Symbol)
        unless refusal
          Internal.misdeclared "the machine #{name} has no refusal:",
                               "add refusal: :your_code, for a call that comes in the wrong status."
        end
        Names.check_refusal(refusal)
        Rule.check_level(accept)

        @name = name
        @refusal = refusal
        @next = binding.local_variable_get(:next)
        @accept = accept
        @because = because
        @moves = []
      end

      # An event that may happen, in the status `from` when the aggregate exists, and the status it leads to.
      def on(event, from: nil, to: nil)
        unless event.is_a?(Class) && event < Event
          Internal.misdeclared "the machine #{name} has a line for a class under Pinky::Event, got #{event.inspect}",
                               "name an event's class."
        end
        [from, to].compact.each do |status|
          next if status.is_a?(Symbol)

          Internal.misdeclared "#{event}: a status is a Symbol, got #{status.inspect}",
                               "write one line for each status the event may happen in, such as from: :boarding."
        end
        unless from || to
          Internal.misdeclared "#{event} has neither from: nor to: in the machine #{name}",
                               "add from:, or to: alone for an event that creates."
        end
        if @moves.any? { |move| move.event == event && move.from == from }
          Internal.misdeclared "#{event} has two lines #{from ? "from #{from}" : "that create"} in the machine #{name}",
                               "keep one. If it could end in two statuses, make two events and let decide pick."
        end

        @moves << Move.new(event:, from:, to:)
      end

      # Every status, in the order the lines name them.
      def statuses = @moves.flat_map { |move| [move.from, move.to] }.compact.uniq

      # Whether the event may happen in this status, which is nil before the aggregate exists.
      def allows?(status, event) = !move(status, event).nil?

      # The status after an event. A history may hold a move that the machine no longer allows. It is never refused, and
      # leaves the status as it was.
      def after(status, event) = move(status, event)&.to || status

      def status_of(state) = state&.public_send(name)

      # A copy of `state` in another status.
      def put(state, status)
        copy = state.dup
        copy.instance_variable_set(:"@#{name}", status)
        copy.freeze
      end

      private

      def move(status, event) = @moves.find { |move| move.event == event && move.from == status }
    end
  end
end
