# frozen_string_literal: true

require_relative "../clock"
require_relative "walk"

module Pinky
  module Internal
    module Prover
      # Runs the app's code for a limited time, in a child process of its own (#398). Whatever the code changes in Ruby's
      # memory, such as a global or a constant's contents, stays in the child, so it can't change what the check finds after
      # it. At the deadline the child is ended with SIGKILL, which no code can rescue, hold back or make wait for a cleanup.
      #
      # Only the answer comes back, through a pipe of Pinky's own: the app's code may write anything on its output. The answer
      # must be small, and Marshal must be able to write it.
      #
      # Without `fork`, as on Windows and JRuby, the code runs in this process, and a stop could leave anything behind. So the
      # check ends at once when the time of one call runs out, with no answer.
      #
      # Ctrl-C stops a walk in this process from another thread (#312). An error from another thread that lands in a hook can
      # end Ruby with "exception reentered (fatal)", which nothing can rescue (#220). So the stop turns the walk's hooks off,
      # waits until the code is out of the one it may be in, and only then raises. It turns them on again as it arrives,
      # before any more of the code runs: the code may rescue it, and then wait for ever, start a thread or end the program,
      # and Watch has to see that.
      class TimeLimit
        # An Interrupt, so that it stops the code in the middle of a walk, which holds back every other error.
        # Ruby asks for the backtrace as it raises a stop in the stopped thread, before any `rescue` or `ensure` there. The stop
        # may still be turning the hooks on, so this waits for it. Nothing in here may raise.
        module AfterTheHooks
          def backtrace
            LOCK.synchronize { nil } if LOCK.locked? && !LOCK.owned?
            super
          end
        end

        class Interrupted < Interrupt
          include AfterTheHooks

          def initialize = super("interrupted")
        end

        # Stops one walk that ran out of time (#175). It isn't an Interrupt, so the app's `rescue Interrupt` doesn't catch it.
        class LateStop < Walk::Stopped
          include AfterTheHooks
        end

        # In seconds, between two looks at the code. Each pause is twice the one before, up to the longest.
        FIRST_PAUSE = 0.001
        LONGEST_PAUSE = 1.0
        # In seconds: how long a walk's code may hold off its stop, or stay in a hook, before the check ends with no answer.
        GRACE = 5
        # Held while the hooks are off, to end a walk, and to end the program: a hook that went on after its walk would stay on.
        LOCK = Mutex.new
        # The exit code of a check with no answer.
        NO_ANSWER = 2
        # What a message about code that ran too long says of the machine (#475).
        BUSY = "A very busy machine can also cause this. If so, run the check again when the machine is less busy."
        PINKY = "#{File.expand_path("../..", __dir__)}/".freeze
        private_constant :AfterTheHooks, :Interrupted, :LateStop, :FIRST_PAUSE, :LONGEST_PAUSE, :LOCK, :NO_ANSWER, :PINKY

        # A walk that its clock stopped (`stop_walk`): its failure, and where the code was then, each frame a path and a line.
        Late = Data.define(:failure, :frames)

        @interrupted = false
        # The one whose walk has its hooks on, or nil.
        @hearing = nil
        @stopped = []

        # Every walk that its clock stopped in this process, the first first. What that code changed stays here, so whoever
        # follows the app's code has no answer after one (Proof.noting_changes). A walk in a child process leaves nothing here.
        def self.stopped = @stopped

        # Turning a walk's hooks on and off: a stop waits until the block has ended, or the code of a walk runs.
        def self.held = Thread.handle_interrupt(Interrupted => :never) { yield }

        # Waits for a stop that has started (`stop_walk`): it raises here, in the walk's thread.
        def self.held_while_stopping = LOCK.synchronize { nil }

        # Whether the person stopped the check, with Ctrl-C. Then it has no answer, even when the code rescued the stop.
        def self.interrupted? = @interrupted

        # For the handler of SIGINT, which takes no lock: stops the walk from another thread. Outside a walk, `held` keeps the
        # stop until the hooks are off. A call with a time limit waits for its child process here, and ends it.
        def self.interrupt
          @interrupted = true
          Thread.new do
            limit = LOCK.synchronize { @hearing }
            limit ? limit.__send__(:stop) : Thread.main.raise(Interrupted.new)
          end
        end

        def self.listening = @hearing
        def self.listening=(limit)
          @hearing = limit
        end

        # Walks, with these hooks on, so that Ctrl-C can stop them. The block is given the TimeLimit, which can stop a walk
        # that runs too long (`stop_walk`).
        def self.hearing(hooks, &) = new(Float::INFINITY).hearing(hooks, &)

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

        # For Pinky's own `fork` and end, which Proof::Ending lets through.
        def self.own
          Thread.current[:pinky_own] = true
          yield
        ensure
          Thread.current[:pinky_own] = nil
        end

        def self.own? = Thread.current[:pinky_own] ? true : false

        # Ends the check. It names the app's code that `code`, a thread, was running then. `what` may end with sentences of its
        # own.
        def self.no_answer(code, what, next_step)
          where = code.backtrace_locations.to_a.find { |frame| !frame.path.to_s.start_with?(PINKY, "<internal:") }
          $stderr.puts "No answer: the app's code at #{where || "an unknown place"} #{what}#{"." unless what.end_with?(".")}\nNext: #{next_step}."
          $stderr.flush
          TimeLimit.own { exit!(NO_ANSWER) }
        end

        def initialize(deadline)
          @deadline = deadline
          @code = Thread.current
          @hooks = []
        end

        # What the block gives, or nil when the deadline passes first, or the child ends without an answer: a `return`, `break`
        # or `throw` out of the block gives none either. An error that the block raises is raised here.
        def run(&)
          return if @deadline <= now

          Process.respond_to?(:fork) ? apart(&) : here(&)
        end

        def hearing(hooks)
          outer = TimeLimit.listening
          begin
            LOCK.synchronize do
              raise Interrupted if TimeLimit.interrupted?

              @hooks = hooks
              TimeLimit.listening = self
            end
            yield self
          ensure
            LOCK.synchronize do
              @hooks = []
              TimeLimit.listening = outer
            end
          end
        end

        # Stops the walk in the code's thread with the failure that the block notes, or gives false when the block gives nil,
        # as for a walk that has ended. It waits until the code is out of the hooks, as Ctrl-C does. Code that stays in one for
        # GRACE ends the check with no answer.
        def stop_walk
          LOCK.synchronize do
            failure = yield or next false

            @hooks.each(&:disable)
            wait(GRACE) { !Watch.hearing?(@code) } or held_off
            TimeLimit.stopped << Late.new(failure:, frames: @code.backtrace_locations.to_a.map { |frame| [frame.path.to_s, frame.lineno] })
            @code.raise(LateStop.new(failure))
            @hooks.each(&:on)
            true
          end
        end

        # The code of a walk that ran out of time didn't end after it was stopped, as when it rescues Exception and loops
        # again. Nothing else can stop it in this process, so the check ends at once, with no answer.
        def held_off
          no_answer("ran for more than #{GRACE} seconds after Pinky stopped it, in a walk with a value that may be unknown",
                    "make that code end for every value, also one that no real state has, and don't rescue Exception there")
        end

        private

        # Every interrupt, Ctrl-C too, waits until the child is reaped, so that none is left running, and none as a zombie.
        def apart(&)
          answers, written = IO.pipe
          parent, alive = IO.pipe
          Thread.handle_interrupt(Object => :never) do
            pid = TimeLimit.own { fork }
            next child(answers, written, parent, alive, &) unless pid

            begin
              written.close
              parent.close
              Thread.handle_interrupt(Object => :immediate) { answer_from(answers) }
            ensure
              ended(pid)
            end
          ensure
            [answers, written, parent, alive].each { |io| io.close unless io.closed? }
          end
        end

        # It never returns, and waits for the parent to end it: nothing of the parent's runs here, no `ensure`, no at_exit and
        # no finalizer. If the parent itself is ended, the child ends too.
        def child(answers, written, parent, alive)
          answers.close
          alive.close
          Signal.trap("INT", "IGNORE") # Ctrl-C reaches every process of the check, and the parent ends this one.
          Thread.new do
            parent.read
            Process.kill(:KILL, Process.pid)
          end
          answer = begin
            [:returned, Thread.handle_interrupt(Object => :immediate) { yield }]
          rescue Exception => e # rubocop:disable Lint/RescueException
            [:raised, e]
          end
          written.write(dumped(answer))
          nil
        ensure
          written.close
          sleep
        end

        def dumped(answer)
          Marshal.dump(answer)
        rescue TypeError
          kind, value = answer
          Marshal.dump([:raised, RuntimeError.new(kind == :raised ? "#{value.class}: #{value.message}" : "an answer that Marshal can't write")])
        end

        def answer_from(answers)
          read = +""
          loop do
            left = @deadline - now
            return if left <= 0
            return unless Clock.wait_readable(answers, left)

            part = answers.read_nonblock(1 << 16, exception: false)
            break if part.nil?

            read << part if part.is_a?(String)
          end
          return if read.empty? || now >= @deadline

          kind, value = begin
            Marshal.load(read) # rubocop:disable Security/MarshalLoad
          rescue ArgumentError, TypeError
            return # The child ended in the middle of its answer.
          end
          kind == :raised ? raise(value) : value
        end

        def ended(pid)
          Process.kill(:KILL, pid)
          Process.wait(pid)
        rescue Errno::ESRCH, Errno::ECHILD
          nil
        end

        def here
          code = Thread.current
          timer = Thread.new do
            # A busy machine may have let the time run out already, and a sleep of less than nothing raises.
            Clock.sleep([@deadline - now, 0].max)
            out_of_time(code)
          end
          begin
            yield
          ensure
            timer.kill.join
          end
        end

        def out_of_time(code)
          no_answer("ran out of time, and this Ruby has no fork, so Pinky can't stop that code without keeping what it left behind",
                    "make that code end for every value, also one that a guard keeps out, or check on a Ruby with fork, such as " \
                    "CRuby on Linux or macOS", code)
        end

        def no_answer(what, next_step, code = @code) = TimeLimit.no_answer(code, what, next_step)

        # The stop is never sent while the code is in a hook: one that lands there can end Ruby (#220). The hooks go on again at
        # once, before it has arrived, because the code may hold it back with a handle_interrupt that nobody can see from here.
        # With them off, a wait or a new thread would then keep the check from ever ending. So a stop that arrives late can
        # still land in a hook.
        def stop
          LOCK.synchronize do
            @hooks.each(&:disable)
            wait { !Watch.hearing?(@code) }
            @code.raise(Interrupted.new)
            @hooks.each(&:on)
          end
        end

        # Whether the block said yes before so many seconds passed.
        def wait(seconds = Float::INFINITY)
          pause = FIRST_PAUSE
          until_then = now + seconds
          until yield
            return false if now >= until_then

            sleep pause
            pause = [pause * 2, LONGEST_PAUSE].min
          end
          true
        end

        def now = Clock.now
      end
    end
  end
end
