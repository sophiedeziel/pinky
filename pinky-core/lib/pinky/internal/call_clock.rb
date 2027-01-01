# frozen_string_literal: true

require_relative "unwatched"

module Pinky
  module Internal
    # A clock in another thread that ends the check, with no answer, when one call of the app's code with real values runs
    # for more than SECONDS: in the search (#475), and when the proof plays again what Z3 found (#492). What that code changed
    # stays in this process, so nothing after it could be trusted.
    #
    # Its thread runs only while `open` does. So it is never open during a walk, whose hooks hear every thread.
    class CallClock
      # In seconds, for one call. The longest in the four apps took 0.12 s.
      SECONDS = 10

      # Gives the block a clock, with `doing`, what the check does then, for the message.
      def self.open(doing)
        clock = new(doing, Thread.current)
        thread = Thread.new { clock.stop_late }
        begin
          yield clock
        ensure
          thread.kill.join
        end
      end

      # What a call was given: its run, or the text itself.
      def self.given(run)
        return run if run.is_a?(String)

        steps = run.map { |step| "#{step.operation.name}(#{step.values.map { |name, value| "#{name}: #{value.inspect}" }.join(", ")})" }
        "in this run: #{steps.empty? ? "the empty system" : steps.join(", then ")}"
      end

      def initialize(doing, code)
        @doing = doing
        @code = code
        @calling = nil
      end

      # Runs one call of the app's code on the clock. `run` is the run of the call, or a text that says what it was given.
      # No timed call may run inside another: the inner one's `ensure` would take the outer one off the clock.
      def timed(run)
        @calling = [Unwatched.now + SECONDS, run]
        yield
      ensure
        @calling = nil
      end

      def stop_late
        loop do
          calling = @calling
          next sleep(1) unless calling

          left = calling.first - Unwatched.now
          next sleep(left) if left.positive?

          out_of_time(calling.last) if @calling.equal?(calling)
        end
      end

      private

      def out_of_time(run)
        Prover::TimeLimit.no_answer(@code, "ran for more than #{SECONDS} seconds #{@doing}, #{CallClock.given(run)}. #{Prover::TimeLimit::BUSY}",
                                    "make that code end for every value that reaches it")
      end
    end
  end
end
