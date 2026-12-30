# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Runs the app's code for a limited time. A timer stops it from another thread, wherever it is: in a loop that asks
      # nothing of an unknown value, or asleep.
      #
      # An error from another thread that lands in a hook can end Ruby with "exception reentered (fatal)", which nothing can
      # rescue (#220). A walk has hooks on. So the timer turns them off, waits until the code is out of the one it may be
      # in, and only then stops it. They go on again once the code was stopped: it may rescue that, and then wait for a
      # thread that ended, which only Watch stops.
      class TimeLimit
        # An Interrupt, so that it stops the code in the middle of a walk, which holds back every other error.
        class OutOfTime < Interrupt; end

        # A method, so that what it starts has its type.
        def self.none = []
        private_class_method :none

        # In seconds, between two looks at the code. Each pause is twice the one before, up to the longest.
        FIRST_PAUSE = 0.001
        LONGEST_PAUSE = 1.0
        PINKY = "#{File.expand_path("../..", __dir__)}/".freeze
        # Held to turn the hooks on or off, to end a walk, and to end the program: a hook that went on after its walk would stay
        # on.
        LOCK = Mutex.new
        # Those whose time is out, while their code still runs.
        LATE = none
        private_constant :OutOfTime, :FIRST_PAUSE, :LONGEST_PAUSE, :PINKY, :LOCK, :LATE

        # The one that this code runs in, or nil. A thread that the code starts is in it too.
        def self.here = Fiber[:pinky_time_limit]

        # Turning a walk's hooks on and off: a stop waits until the block has ended, or the code of a walk runs.
        def self.held = Thread.handle_interrupt(OutOfTime => :never) { yield }

        # Walks, with these hooks on.
        def self.hearing(hooks, &walks) = (limit = here) ? limit.hearing(hooks, &walks) : walks.call

        # For what ends the program, or starts a second one that would go on with the check. Watch stops the walk before
        # that happens, but not while its hooks are off. So it is refused in every thread until the code has ended, since the
        # code can ask any of them. A thread that started meanwhile may do it later, and is refused for good.
        def self.unless_late(name)
          locked = false
          LOCK.synchronize do
            locked = true
            raise SystemExit, name if LATE.any? || here&.late? || Thread.current.thread_variable_get(:pinky_late)

            yield
          end
        rescue ThreadError
          raise if locked

          yield # Ruby takes no lock in a signal's handler. The signal is from the person, not from the code.
        end

        def initialize(deadline)
          @deadline = deadline
          @code = Thread.current
          @hooks = []
          @late = false
        end

        # What the block gives, or nil when the deadline passes first. The code can rescue what stops it, so the time is
        # looked at again when it returns, and a late answer is none.
        def run
          left = @deadline - now
          return if left <= 0

          before = Thread.list
          TimeLimit.held do
            timer = Thread.new do
              sleep left
              stop
            end
            begin
              Fiber[:pinky_time_limit] = self
              value = Thread.handle_interrupt(OutOfTime => :immediate) { yield }
              value if !@late && now < @deadline
            ensure
              timer.kill.join
              Fiber[:pinky_time_limit] = nil
              # A thread doesn't inherit the storage from a fiber that has its own.
              (Thread.list - before).each { |thread| thread.thread_variable_set(:pinky_late, true) } if @late
              LOCK.synchronize { LATE.delete(self) }
            end
          end
        rescue OutOfTime
          nil
        end

        def hearing(hooks)
          LOCK.synchronize do
            # The time ran out while they went on, so the timer left them on. The walk mustn't start.
            raise OutOfTime if @late

            @hooks = hooks
          end
          yield
        ensure
          LOCK.synchronize { @hooks = [] }
        end

        def late? = @late

        private

        def stop
          LOCK.synchronize do
            @late = true
            LATE << self
            @hooks.each(&:disable)
            wait { !Watch.hearing?(@code) }
            @code.raise(OutOfTime)
          end
          # The walk may end meanwhile: then `run` ends this thread.
          wait { |pause| !@code.pending_interrupt?(OutOfTime) || (pause == LONGEST_PAUSE && held_back?) }
          LOCK.synchronize { @hooks.each(&:on) }
        end

        def wait
          pause = FIRST_PAUSE
          until yield pause
            sleep pause
            pause = [pause * 2, LONGEST_PAUSE].min
          end
        end

        # Whether the code itself holds the stop back. It then arrives as Ruby leaves that handle_interrupt, which is outside
        # any hook, so they can go on before.
        def held_back?
          frames = @code.backtrace_locations.to_a
          # Only what `run` runs: who calls it may use handle_interrupt too, as `pnk check` does.
          inside = frames.take_while { |frame| frame.base_label != "run" || frame.path != __FILE__ }
          inside.any? { |frame| frame.base_label == "handle_interrupt" && !frame.path.to_s.start_with?(PINKY) }
        end

        def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
