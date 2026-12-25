# frozen_string_literal: true

module Pinky
  module Internal
    # What can be said of an operation as soon as its class body ends, so that it is refused when the app loads, however
    # it loads. A class that no `class` line writes has no such end, and waits for its first use.
    module AtLoad
      def self.watch(operation)
        return unless operation.name

        # Ruby ends a body that an error goes through too, without saying so. What is raised here would replace it.
        failing = false
        hook = TracePoint.new(:end, :raise, :rescue) do |point|
          next failing = point.event == :raise unless point.event == :end
          next unless point.self.equal?(operation)

          point.disable
          check(operation) unless failing
        end
        hook.enable(target_thread: Thread.current)
      end

      def self.check(operation)
        Declaration.check_emits(operation)
      rescue ArgumentError => e
        # From the app's line, which is the body's `end`, and not from Pinky's.
        e.set_backtrace(caller.drop_while { |line| line.start_with?(__dir__.to_s) })
        raise e, cause: nil
      end
      private_class_method :check
    end
  end
end
