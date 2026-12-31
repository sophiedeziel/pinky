# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Plays one step as plain Ruby, with real values, to see whether it goes wrong as the prover said.
      module Plain
        # The file that runs the app's code in a step.
        STEP = File.expand_path("../transition.rb", __dir__.to_s)

        # What the creation raises with this input, judged against this rule alone, or nil when it raises nothing.
        def self.raised(operation, rule, input)
          Current.judging { Transition.new(operation).judge(nil, operation.input.new(**input), only: rule) }
          nil
        rescue Violation, Run::Failure => e
          e
        end

        # Whether two errors are one bug: of one class, with the same message, or raised at the same lines of the app, since
        # a message may name a value. An error that Pinky's own step raises has no line of the app.
        def self.same?(one, other)
          return false unless one.class == other.class

          lines = app_lines(one)
          Run.described(one) == Run.described(other) || (!lines.empty? && lines == app_lines(other))
        end

        # Where an error was raised, up to the step that ran the app's code. An app's error may answer this itself, and
        # raise: then it has no known line.
        def self.app_lines(error)
          error.backtrace_locations.to_a.take_while { |line| line.absolute_path != STEP }.map(&:to_s)
        rescue Run::Failure
          []
        end

        # What a finding says of an error that the app's code raised.
        def self.error(called, error)
          begin
            return Run.text(error.message) if error.is_a?(Violation)
          rescue Run::Failure
            nil # Its message raised (#387): it is told as any other error.
          end
          "#{called} raised #{Run.described(error)}.\n#{Run::CORRECT}"
        end

        # Why the step goes wrong, as a sentence with a next step, or nil when it doesn't.
        def self.problem(operation, rule, before, input)
          outcome = Current.judging { Transition.new(operation).judge(before, operation.input.new(**input), only: rule) }
          outcome.message(operation) if outcome.is_a?(Transition::Broken) && outcome.rule.equal?(rule)
        rescue Violation, Run::Failure => e
          error(operation, e)
        end
      end
    end
  end
end
