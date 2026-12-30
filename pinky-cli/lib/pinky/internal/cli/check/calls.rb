# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # Writes a run as numbered calls, as a person would type them, such as `1. Passes.issue(rides: 1)`. What a call
        # creates gets a name, `pass_1`, and the later calls use it.
        class Calls
          def self.of(run) = new(run).lines

          # The same calls as data, beside those lines.
          def self.data(run) = { text: of(run), calls: new(run).calls }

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
              "#{at + 1}. #{home}.#{Names.snake(own)}(#{given})#{" # creates #{made.join(" and ")}" if made&.any?}#{missing(step)}"
            end
          end

          # An id is what an earlier call created, by the name that it has here.
          def calls
            @run.steps.each_with_index.map do |step, at|
              called = step.operation
              home, _, own = called.name.to_s.rpartition("::")
              input = step.values.transform_values { |value| value.is_a?(Id) ? { id: written(value) } : value }
              { call: "#{home}.#{Names.snake(own)}", input:, creates: at < @run.steps.size - 1 ? created(called) : [] }
            end
          end

          private

          # The names of what a call creates. A run counts what it creates in the order of a flow's parts (Run.made).
          def created(called)
            # escape: Steep doesn't narrow the union by the comparison.
            operations = called < Flow ? called.parts.map(&:operation) : [_ = called]
            operations.select { |operation| operation.verb == :creates }.map do |operation|
              kind = operation.aggregate
              word = word(kind)
              @names[Run.made(kind, @names.size + 1)] = "#{word}_#{@counts[word] += 1}"
            end
          end

          def written(value)
            return value.inspect unless value.is_a?(Id)

            @names[value] || "missing_#{word(value.kind)}"
          end

          # An app can't build an id, but one of another store finds nothing in this one.
          def missing(step)
            step.values.values.uniq.map do |id|
              next unless id.is_a?(Id) && !@names.key?(id)

              " # missing_#{word(id.kind)} names no #{Names.words(id.kind)}, as an id made in Pinky.from_empty { … } does here"
            end.join
          end

          def word(kind) = Names.words(kind).tr(" ", "_")
        end
      end
    end
  end
end
