# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # `exit!` and `exec` end the process at once, and nothing can rescue them: a check would stop without a word, and look
      # like a pass. While the app's code is tried, they raise SystemExit, as `exit` does. Only a check loads this.
      module Ending
        def self.refused
          Fiber[:pinky_ending] = true
          yield
        ensure
          Fiber[:pinky_ending] = nil
        end

        # During a walk they are called for real, and Watch stops the walk before they do anything. An error could be rescued.
        def self.watched
          Fiber[:pinky_ending] = nil
          yield
        ensure
          Fiber[:pinky_ending] = true
        end

        module Refused
          def exit!(...) = Fiber[:pinky_ending] ? raise(SystemExit, "exit!") : Prover::TimeLimit.unless_late("exit!") { super }
          def exec(...) = Fiber[:pinky_ending] ? raise(SystemExit, "exec") : Prover::TimeLimit.unless_late("exec") { super }
        end

        # Ruby calls `_fork` for Kernel#fork, Process.fork and IO.popen("-"), and not for Process.daemon. The child would go on
        # with the check.
        module RefusedFork
          def _fork = Prover::TimeLimit.unless_late("fork") { super }
        end

        module RefusedInside
          include Refused

          private :exit!, :exec
        end

        [Kernel.singleton_class, Process.singleton_class].each { |home| home.prepend(Refused) }
        Kernel.prepend(RefusedInside)
        Process.singleton_class.prepend(RefusedFork)
      end
    end
  end
end
