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
        Declaration.check_body(operation)
      rescue ArgumentError => e
        # From the app's line, and not from Pinky's: the one that the error points to, or else the body's `end`.
        own = "#{File.dirname(__dir__.to_s)}/"
        e.set_backtrace((e.backtrace || []).drop_while { |line| line.start_with?(own) })
        raise e, cause: nil
      end
      private_class_method :check
    end
  end
end
