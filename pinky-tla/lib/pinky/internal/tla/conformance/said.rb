# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      module Conformance
        # How a comparison writes what it found, and a record of the code as the spec writes it.
        module Said
          def self.values(model)
            known = model.reject { |name, _| name.end_with?(", its characters") }
            known.empty? ? "for any call" : "for example with #{known.map { |name, value| "#{name} #{value}" }.join(", ")}"
          end

          def self.outcome(outcome)
            return "Pinky can't follow it: #{outcome.reason}, at #{outcome.location}" if outcome.is_a?(Prover::NoTranslation)

            error = outcome.error if outcome.is_a?(Prover::Raised)
            return "the spec has no value there: #{error.message}, at #{error.unit}.tla:#{error.line}" if error.is_a?(Evaluator::Unevaluated)

            return "the spec has no value there: #{error.message}" if error.is_a?(Evaluator::Values::Unclear)

            "the code raises #{error.class}: #{Run.text(error&.message).lines.first.to_s.strip}"
          end

          # The module's rules that weren't taken as true, which can be why something breaks.
          def self.left_out(assumed)
            assumed.left_out.map { |rule, gap| "Pinky can't follow the module's rule #{rule.sentence.inspect}, at #{gap.location}, so it wasn't taken as true" }
          end

          # Every record of a state of the whole store, as a person reads it.
          def self.system(system)
            said = system.map { |id, state| "#{Export::Names.short(id.kind)} #{record(state).pairs.map { |name, value| "#{name} #{value.is_a?(Id) ? id(value, system) : value.inspect}" }.join(", ")}" }.join("; ")
            said.empty? ? "no record" : said
          end

          # The input of a call from that state.
          def self.input(values, system)
            return "no input" if values.empty?

            values.map { |name, value| "#{name} #{value.is_a?(Id) ? id(value, system) : value.inspect}" }.join(", ")
          end

          def self.id(value, system) = system.key?(value) ? "the id of that #{Export::Names.short(value.kind)}" : "an id of no record"

          # A state as the spec writes it.
          def self.record(state)
            kind = state.class
            # escape: what a field holds, whatever the app's own reader says.
            fields = kind.fields.to_h { |field| [field.name.name, state.instance_variable_get(:"@#{field.name}")] }
            machine = kind.machine
            fields[machine.name.name] = state.instance_variable_get(:"@#{machine.name}").name if machine
            Evaluator::Values::Function.new(fields)
          end
        end
      end
    end
  end
end
