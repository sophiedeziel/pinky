# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # Writes a run as numbered calls, as a person would type them, such as `1. Passes.issue(rides: 1)`. What a call
        # creates gets a name, `pass_1`, and the later calls use it.
        class Calls
          def self.of(run) = new(run).lines

          def initialize(run)
            @run = run
            @names = {}
            @counts = Hash.new(0)
          end

          def lines
            @run.steps.each_with_index.map do |step, at|
              given = step.values.map { |name, value| "#{name}: #{written(value)}" }.join(", ")
              called = step.operation
              home, _, own = called.name.to_s.rpartition("::")
              # The last call is the one that goes wrong, so it creates nothing.
              made = created(called) if at < @run.steps.size - 1
              "#{at + 1}. #{home}.#{Names.snake(own)}(#{given})#{" # creates #{made.join(" and ")}" if made&.any?}"
            end
          end

          private

          # The names of what a call creates. A run counts what it creates in the order of a flow's parts (Run.made).
          def created(called)
            # escape: Steep doesn't narrow the union by the comparison.
            operations = called < Flow ? called.parts.map(&:operation) : [_ = called]
            operations.select { |operation| operation.verb == :creates }.map do |operation|
              kind = operation.aggregate
              word = Names.words(kind).tr(" ", "_")
              @names[Run.made(kind, @names.size + 1)] = "#{word}_#{@counts[word] += 1}"
            end
          end

          def written(value)
            return value.inspect unless value.is_a?(Id)

            @names[value] || "an id that names no #{Names.words(value.kind)}"
          end
        end
      end
    end
  end
end
