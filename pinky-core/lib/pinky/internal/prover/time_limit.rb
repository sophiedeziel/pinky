# frozen_string_literal: true

module Pinky
  module Internal
    module Prover
      # Runs the app's code for a limited time. A timer stops it from another thread, wherever it is: in a loop that asks
      # nothing of an unknown value, or asleep.
      #
      # An error from another thread that lands in a hook can end Ruby with "exception reentered (fatal)", which nothing can
      # rescue (#220). A walk has hooks on. So the timer turns them off, waits until the code is out of the one it may be in,
      # and only then stops it.
      # The stop turns them on again as it arrives, before any more of the code runs: the code may rescue it, and then wait
      # for ever, start a thread or end the program, and Watch has to see that.
      class TimeLimit
        # An Interrupt, so that it stops the code in the middle of a walk, which holds back every other error.
        class OutOfTime < Interrupt
          def initialize = super("out of time")

          # Ruby asks for it as it raises the error in the stopped thread, before any `rescue` or `ensure` there. The timer may
          # still be turning the hooks on, so this waits for it. Nothing in here may raise.
          def backtrace
            LOCK.synchronize { nil } if LOCK.locked? && !LOCK.owned?
            super
          end
        end

        # In seconds, between two looks at the code. Each pause is twice the one before, up to the longest.
        FIRST_PAUSE = 0.001
        LONGEST_PAUSE = 1.0
        # In seconds, between two stops. Long enough for the code's own cleanup: one that a second stop cuts short leaves no
        # answer (Proof.noting_changes).
        AGAIN = 10.0
        # Held while the hooks are off, to end a walk, and to end the program: a hook that went on after its walk would stay on.
        LOCK = Mutex.new
        private_constant :OutOfTime, :FIRST_PAUSE, :LONGEST_PAUSE, :AGAIN, :LOCK

        @stopped_again = false

        # Whether any code in this process was stopped more than once. The second stop may have cut its cleanup short, so what
        # it leaves behind, such as a global that it didn't put back, can change every answer from then on.
        def self.stopped_again? = @stopped_again
        def self.stopping_again = @stopped_again = true

        # The one that this code runs in, or nil.
        def self.here = Fiber[:pinky_time_limit]

        # Turning a walk's hooks on and off: a stop waits until the block has ended, or the code of a walk runs.
        def self.held = Thread.handle_interrupt(OutOfTime => :never) { yield }

        # Walks, with these hooks on.
        def self.hearing(hooks, &walks) = (limit = here) ? limit.hearing(hooks, &walks) : walks.call

        # For what ends the program, or starts a second one that would go on with the check. Watch stops the walk before that
        # happens, so this waits until its hooks are on.
        def self.with_hooks_on
          locked = false
          LOCK.synchronize do
            locked = true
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

          outer = TimeLimit.here
          TimeLimit.held do
            timer = Thread.new do
              sleep left
              stop
              stop_again
            end
            begin
              Fiber[:pinky_time_limit] = self
              value = Thread.handle_interrupt(OutOfTime => :immediate) { yield }
              value if now < @deadline
            ensure
              timer.kill.join
              Fiber[:pinky_time_limit] = outer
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

        private

        # The stop is never sent while the code is in a hook: one that lands there can end Ruby (#220). The hooks go on again at
        # once, before it has arrived, because the code may hold it back with a handle_interrupt that nobody can see from here.
        # With them off, a wait or a new thread would then keep the check from ever ending. So a stop that arrives late can
        # still land in a hook.
        def stop
          LOCK.synchronize do
            @late = true
            @hooks.each(&:disable)
            wait { !Watch.hearing?(@code) }
            @code.raise(OutOfTime.new)
            @hooks.each(&:on)
          end
        end

        # The code can go on after a stop: it rescued it, or the stop came while Ruby asked an error for its backtrace, and was
        # gone after that. So it is stopped again until `run` ends this thread, but never while a stop still has to arrive.
        def stop_again
          loop do
            sleep AGAIN
            next if @code.pending_interrupt?

            TimeLimit.stopping_again
            stop
          end
        end

        def wait
          pause = FIRST_PAUSE
          until yield
            sleep pause
            pause = [pause * 2, LONGEST_PAUSE].min
          end
        end

        def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
