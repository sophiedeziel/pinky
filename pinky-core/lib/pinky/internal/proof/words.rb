# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Writes a state and an input for a person to read. The finding itself keeps the whole values, which a replay needs.
      class Words
        # The most characters of a text that are written.
        LONGEST = 40

        # What goes wrong when an operation takes `field` past its limit. `problem` is what Pinky::Violation said.
        def self.past_limit_problem(operation, problem, field)
          "#{operation} takes #{field} past its limit: #{problem.split("\nNext: ").first}"
        end

        # What to do about it.
        # `problem` says which of the two limits was passed.
        def self.past_limit_next(field, problem)
          "refuse this call with a guard, or #{problem.include?("#{field} must be at least ") ? "lower" : "raise"} the limit of #{field}"
        end

        # The whole of it, for a run that shows it. The state is nil when the operation creates.
        def self.past_limit(operation, problem, field, state, input)
          words = new(state, input)
          "#{past_limit_problem(operation, problem, field)}\n" \
            "This happens #{"from #{words.state} " if state}with #{words.input}.\n" \
            "Next: #{past_limit_next(field, problem)}."
        end

        # A message that names the other fields this operation takes past their limits too, before its next steps.
        def self.also_past(message, fields)
          told, steps = message.split("\nNext: ", 2)
          "#{told}\nIt can also take #{fields.join(" and ")} past #{fields.size == 1 ? "its limit" : "their limits"}.\nNext: #{steps}"
        end

        def initialize(state, input)
          @state = state
          @input = input
          values = [held, input].flat_map(&:values)
          @unknown = values.filter_map { |value| value if value.is_a?(Id) && value.kind == Aggregate }.uniq
        end

        def state = (state = @state) ? "#<#{state.class} #{written(held)}>" : "nothing"
        def input = "{#{written(@input)}}"

        private

        # What the state holds, whatever the app's own to_h or readers say.
        def held
          state = @state or return {}

          names = [*state.class.fields.map(&:name), state.class.machine&.name].compact
          names.to_h { |name| [name, state.instance_variable_get(:"@#{name}")] }
        end

        def written(values) = values.map { |name, value| "#{name}: #{word(value)}" }.join(", ")

        def word(value)
          case value
          when String then text(value)
          when Id then id(value)
          else value.inspect
          end
        end

        def text(value)
          value.length > LONGEST ? "#{value[0, LONGEST].inspect}… (#{value.length} characters)" : value.inspect
        end

        # An id that the prover made up names nothing. A rule can depend on whether two are the same, so then each has a
        # letter.
        def id(value)
          return value.inspect unless value.kind == Aggregate

          letter = " (#{("A".."ZZ").to_a[@unknown.index(value).to_i]})" if @unknown.size > 1
          "an id that names no aggregate#{letter}"
        end
      end
    end
  end
end
