# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # `exit!` and `exec` end the process at once, and nothing can rescue them. `Process.daemon` ends it too, and goes on in
      # another one, and `fork` splits it in two (#319). A check would stop without a word, and look like a pass. While Pinky
      # tries the app's code, each raises SystemExit, as `exit` does, in every thread: one that the app started while it loaded
      # too. Only a check loads this.
      module Ending
        @refused = false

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
          was = Fiber[:pinky_walk] ? true : nil
          begin
            Fiber[:pinky_walk] = true
            yield
          ensure
            Fiber[:pinky_walk] = was
          end
        end

        def self.refused? = @refused && !Fiber[:pinky_walk]

        # What SystemExit says for each, and what the program says when one ended it from a thread.
        CALLS = %w[exit! exec Process.daemon fork].freeze

        module Refused
          def exit!(...) = Ending.refused? ? raise(SystemExit, "exit!") : super
          def exec(...) = Ending.refused? ? raise(SystemExit, "exec") : super
        end

        module RefusedInside
          include Refused

          private :exit!, :exec
        end

        # `fork`, `Process.fork` and `IO.popen("-")` all call `Process._fork`. `Process.daemon` doesn't.
        module Splits
          def daemon(...) = Ending.refused? ? raise(SystemExit, "Process.daemon") : super
          def _fork(...) = Ending.refused? ? raise(SystemExit, "fork") : super
        end

        [Kernel.singleton_class, Process.singleton_class].each { |home| home.prepend(Refused) }
        Process.singleton_class.prepend(Splits)
        Kernel.prepend(RefusedInside)
      end
    end
  end
end
