# frozen_string_literal: true

module Pinky
  module Internal
    class Proof
      # Writes a state and an input for a person to read. The finding itself keeps the whole values, which a replay needs.
      class Words
        # The most characters of a text that are written.
        LONGEST = 40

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
