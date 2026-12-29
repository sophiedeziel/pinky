# frozen_string_literal: true

require "json"

module Pinky
  module Internal
    class Contract
      # A contract as JSON, laid out for a reviewer: whatever holds no other entry is on one line, so that a changed promise
      # is a changed line. What there is nothing to say about is left out.
      module Text
        def self.of(contract) = "#{written(plain(contract), "")}\n"

        def self.plain(value)
          case value
          when Data then value.to_h.compact.to_h { |name, held| [name.name, plain(held)] }
          when Array then value.map { |held| plain(held) }
          when String, Integer, true, false then value
          else raise ArgumentError, "a contract holds plain values only, got #{value.class}.\nNext: report this to Pinky: it is a bug in Pinky, not in the app."
          end
        end
        private_class_method :plain

        def self.written(value, indent)
          inner = "#{indent}  "
          case value
          when Hash
            pairs = value.map { |name, held| "#{JSON.generate(name)}: #{written(held, inner)}" }
            wrap("{", pairs, "}", indent, value.values.any? { |held| entries?(held) })
          when Array
            wrap("[", value.map { |held| written(held, inner) }, "]", indent, value.any?(Hash))
          else JSON.generate(value)
          end
        end
        private_class_method :written

        def self.entries?(value) = value.is_a?(Hash) || (value.is_a?(Array) && value.any?(Hash))
        private_class_method :entries?

        def self.wrap(open, held, close, indent, long)
          return "#{open}#{held.join(", ")}#{close}" unless long

          "#{open}\n#{held.map { |line| "#{indent}  #{line}" }.join(",\n")}\n#{indent}#{close}"
        end
        private_class_method :wrap
      end
    end
  end
end
