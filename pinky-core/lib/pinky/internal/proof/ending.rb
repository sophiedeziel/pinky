# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # `exit!` and `exec` end the process at once, and nothing can rescue them. `Process.daemon` ends it too, and goes on in
      # another one, and `fork` splits it in two (#319). A check would stop without a word, and look like a pass. While Pinky
      # tries the app's code, each raises SystemExit, as `exit` does, in every thread: one that the app started while it loaded
      # too. Only a check loads this. pnk check refuses them from before the app loads until the program ends (#415).
      # Pinky's own `fork` and end pass (Prover::TimeLimit).
      module Ending
        @refused = false

        # For the rest of the process: for a command that owns it, such as pnk check.
        def self.refuse
          @refused = true
        end

        def self.refused
          was = @refused
          begin
            @refused = true
            yield
          ensure
            @refused = was
          end
        end

        # During a walk they are called for real, and Watch stops the walk before they do anything. An error could be rescued.
        def self.watched
          was = Fiber[:pinky_walking] ? true : nil
          begin
            Fiber[:pinky_walking] = true
            yield
          ensure
            Fiber[:pinky_walking] = was
          end
        end

        def self.refused? = @refused && !Fiber[:pinky_walking] && !Prover::TimeLimit.own?

        # Its status is 2, no answer (RFC 0008), should it end the program: on Ruby 4, one raised in trap(:EXIT) does, after the
        # report (#415).
        def self.refuse_call(call) = raise(SystemExit.new(2, call))

        # What SystemExit says for each, and what the program says when one ended it from a thread.
        CALLS = %w[exit! exec Process.daemon fork].freeze

        module Refused
          def exit!(...) = Ending.refused? ? Ending.refuse_call("exit!") : Prover::TimeLimit.with_hooks_on { super }
          def exec(...) = Ending.refused? ? Ending.refuse_call("exec") : Prover::TimeLimit.with_hooks_on { super }
        end

        module RefusedInside
          include Refused

          private :exit!, :exec
        end

        # Ruby calls `_fork` for Kernel#fork, Process.fork and IO.popen("-"), and not for Process.daemon. The child would go on
        # with the check.
        module Splits
          def daemon(...) = Ending.refused? ? Ending.refuse_call("Process.daemon") : Prover::TimeLimit.with_hooks_on { super }
          def _fork = Ending.refused? ? Ending.refuse_call("fork") : Prover::TimeLimit.with_hooks_on { super }
        end

        [Kernel.singleton_class, Process.singleton_class].each { |home| home.prepend(Refused) }
        Process.singleton_class.prepend(Splits)
        Kernel.prepend(RefusedInside)
      end
    end
  end
end
