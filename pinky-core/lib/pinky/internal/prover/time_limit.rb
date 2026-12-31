# frozen_string_literal: true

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
      class TimeLimit
        # The exit code of a check with no answer.
        NO_ANSWER = 2
        PINKY = "#{File.expand_path("../..", __dir__)}/".freeze
        private_constant :NO_ANSWER, :PINKY

        # For Pinky's own `fork` and end, which Proof::Ending lets through.
        def self.own
          Thread.current[:pinky_own] = true
          yield
        ensure
          Thread.current[:pinky_own] = nil
        end

        def self.own? = Thread.current[:pinky_own] ? true : false

        def initialize(deadline)
          @deadline = deadline
        end

        # What the block gives, or nil when the deadline passes first, or the child ends without an answer: a `return`, `break`
        # or `throw` out of the block gives none either. An error that the block raises is raised here.
        def run(&)
          return if @deadline <= now

          Process.respond_to?(:fork) ? apart(&) : here(&)
        end

        private

        # Every interrupt, Ctrl-C too, waits until the child is reaped, so that none is left running, and none as a zombie.
        def apart(&)
          answers, written = IO.pipe
          parent, alive = IO.pipe
          Thread.handle_interrupt(Object => :never) do
            pid = TimeLimit.own { Process.fork }
            child(answers, written, parent, alive, &) unless pid
            begin
              written.close
              parent.close
              Thread.handle_interrupt(Object => :immediate) { answer_from(answers) }
            ensure
              ended(pid)
            end
          end
        ensure
          [answers, written, parent, alive].each { |io| io.close unless io.closed? }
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
            return if left <= 0 || !IO.select([answers], nil, nil, left)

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
            sleep(@deadline - now)
            out_of_time(code)
          end
          begin
            yield
          ensure
            timer.kill.join
          end
        end

        # It names the app's code that was running then.
        def out_of_time(code)
          where = code.backtrace_locations.to_a.find { |frame| !frame.path.to_s.start_with?(PINKY) }
          $stderr.puts "No answer: the app's code at #{where || "an unknown place"} ran out of time, and this Ruby has no fork, " \
                       "so Pinky can't stop that code without keeping what it left behind.\n" \
                       "Next: make that code end for every value, also one that a guard keeps out, or check on a Ruby with fork, " \
                       "such as CRuby on Linux or macOS."
          $stderr.flush
          TimeLimit.own { Process.exit!(NO_ANSWER) }
        end

        def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      end
    end
  end
end
