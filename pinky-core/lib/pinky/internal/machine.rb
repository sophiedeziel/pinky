# frozen_string_literal: true

module Pinky
  module Internal
    # A rule about an aggregate's status: which events may happen in which status, and where each one leads (RFC 0004).
    # It alone writes the status. The status guards are derived from it.
    class Machine
      # One line. `from` is nil for an event that creates, and `to` is nil when the status stays as it is.
      # `refusal` and `next` are the line's own, or nil.
      Move = Data.define(:event, :from, :to, :refusal, :next)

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

      # An event that may happen, in the status `from` when the aggregate exists, and the status it leads to. `refusal`
      # and `next` answer a call that comes when this event may not happen, in place of the machine's.
      def on(event, from: nil, to: nil, refusal: nil, next: nil)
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

        move = Move.new(event:, from:, to:, refusal:, next:)
        check_refusal(move) if move.refusal || move.next
        @moves << move
      end

      # The reader that the aggregate got when it declared this machine.
      def reads_with(reader)
        @reader = reader
      end

      # Whether a state of `aggregate` reads its status as the machine wrote it: the app hasn't defined the reader again,
      # in the class or in a module it prepends or includes. Only then is it known, without running anything, which status a
      # state has.
      def own_reader?(aggregate) = aggregate.instance_method(name) == @reader

      # The code and the next step for a call refused because `event` may not happen. A line with a code of its own
      # never takes the machine's next step, which was written for another reason.
      def refusal_for(event)
        own = @moves.find { |move| move.event == event && (move.refusal || move.next) }
        return [refusal, self.next] unless own

        [own.refusal || refusal, own.next]
      end

      # Every status, in the order the lines name them.
      def statuses = @moves.flat_map { |move| [move.from, move.to] }.compact.uniq

      # The statuses in which at least one of these events may happen, in the order of the lines.
      def statuses_for(events) = @moves.select { |move| events.include?(move.event) }.filter_map(&:from).uniq

      # Whether the event may happen in this status, which is nil before the aggregate exists.
      def allows?(status, event) = !move(status, event).nil?

      # The status after an event. An event stream may hold a move that the machine no longer allows. It is never refused, and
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

      def check_refusal(move)
        Names.check_refusal(move.refusal) if move.refusal
        unless move.from
          Internal.misdeclared "#{move.event} creates, so no status refuses it, but its line has a refusal: or a next:",
                               "remove them from this line."
        end
        return if @moves.none? { |other| other.event == move.event && (other.refusal || other.next) }

        Internal.misdeclared "#{move.event} has a refusal: or a next: on two lines of the machine #{name}",
                             "keep them on one line: they answer for the event in every status it may not happen in."
      end

      def move(status, event) = @moves.find { |move| move.event == event && move.from == status }
    end
  end
end
