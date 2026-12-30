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
          def initialize(limit = nil)
            super("out of time")
            @limit = limit
          end

          # Ruby asks for it as it raises the error in the stopped thread, before any `rescue` or `ensure` there. Nothing in
          # here may raise.
          def backtrace
            @limit&.arrived
            super
          end
        end

        # A method, so that what it starts has its type.
        def self.none = []
        private_class_method :none

        # In seconds, between two looks at the code. Each pause is twice the one before, up to the longest.
        FIRST_PAUSE = 0.001
        LONGEST_PAUSE = 1.0
        PINKY = "#{File.expand_path("../..", __dir__)}/".freeze
        # Held to turn the hooks off, to end a walk, and to end the program: a hook that went on after its walk would stay on.
        LOCK = Mutex.new
        # Those whose walk has its hooks off.
        DEAF = none
        private_constant :OutOfTime, :FIRST_PAUSE, :LONGEST_PAUSE, :PINKY, :LOCK, :DEAF

        # The one that this code runs in, or nil.
        def self.here = Fiber[:pinky_time_limit]

        # Turning a walk's hooks on and off: a stop waits until the block has ended, or the code of a walk runs.
        def self.held = Thread.handle_interrupt(OutOfTime => :never) { yield }

        # Walks, with these hooks on.
        def self.hearing(hooks, &walks) = (limit = here) ? limit.hearing(hooks, &walks) : walks.call

        # For what ends the program, or starts a second one that would go on with the check. Watch stops the walk before
        # that happens, but not while its hooks are off.
        def self.unless_deaf(name)
          locked = false
          LOCK.synchronize do
            locked = true
            raise SystemExit, name if DEAF.any?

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
          @deaf = false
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
            end
            begin
              Fiber[:pinky_time_limit] = self
              value = Thread.handle_interrupt(OutOfTime => :immediate) { yield }
              value if now < @deadline
            ensure
              timer.kill.join
              Fiber[:pinky_time_limit] = outer
              DEAF.delete(self)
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

        # The stop is in the thread of the code. Ruby asks for its backtrace only there, not in the timer's. It takes no lock:
        # the walk that has these hooks can't end meanwhile, since it is this thread's.
        def arrived = listen

        private

        def stop
          LOCK.synchronize do
            @late = true
            DEAF << self
            @deaf = true
            @hooks.each(&:disable)
            wait { !Watch.hearing?(@code) }
            @code.raise(OutOfTime.new(self))
          end
          # The walk may end meanwhile: then `run` ends this thread.
          wait { !@deaf || held_back? }
          LOCK.synchronize { listen }
        end

        # Turns the hooks on again, once: the timer and the stop may both ask.
        def listen
          deaf, @deaf = @deaf, false
          return unless deaf

          @hooks.each(&:on)
          DEAF.delete(self)
        end

        def wait
          pause = FIRST_PAUSE
          until yield
            sleep pause
            pause = [pause * 2, LONGEST_PAUSE].min
          end
        end

        # Whether the code may hold the stop back itself, with a handle_interrupt of its own. The hooks then go on before the
        # stop arrives: with them off, a wait or a new thread in there would keep the check from ever ending. It is a choice
        # and no proof: the stop could still land in a hook (#220), but only in such code, and in a fiber of the code.
        def held_back?
          frames = @code.backtrace_locations.to_a
          # Only what `run` runs: who calls it may use handle_interrupt too, as `pnk check` does.
          inside = frames.take_while { |frame| frame.base_label != "run" || frame.path != __FILE__ }
          # The code is in another fiber. Ruby gives only the frames of the one that runs, so nobody sees what is around it.
          return true if inside.size == frames.size

          inside.any? { |frame| frame.base_label == "handle_interrupt" && !frame.path.to_s.start_with?(PINKY) }
        end

        def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
