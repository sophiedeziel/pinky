# frozen_string_literal: true

module Pinky
  module Internal
    # The time that Pinky's time limits read, and how their clocks wait for it. A test puts in a clock of its own (`use`),
    # which it moves forward, so that no test waits for a real limit (#526). The clock is the same in every thread, and a child
    # process (Prover::TimeLimit) keeps its parent's.
    module Clock
      # The computer's own clock.
      module Real
        def self.now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        def self.sleep(seconds) = Kernel.sleep(seconds)
        def self.wait_readable(io, seconds) = io.wait_readable(seconds)
      end

      @time = Real

      # In seconds, from any start.
      def self.now = @time.now
      # Waits until this many seconds have passed on the clock.
      def self.sleep(seconds) = @time.sleep(seconds)
      # Waits until `io` can be read, and says so, or gives nil once this many seconds have passed on the clock.
      def self.wait_readable(io, seconds) = @time.wait_readable(io, seconds)

      # Runs the block with `time` as the clock: an object with the three methods above.
      def self.use(time)
        outer = @time
        @time = time
        begin
          yield
        ensure
          @time = outer
        end
      end
    end
  end
end
