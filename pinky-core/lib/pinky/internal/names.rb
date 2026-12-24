# frozen_string_literal: true

module Pinky
  module Internal
    # Names an app may not give its values.
    module Names
      # Reserved for call options, such as a call's identity, under `pinky:` (RFC 0008, "The DSL").
      RESERVED_FOR_INPUTS = %i[pinky].freeze

      # Raises if no input may be called `name`. Every place that names an input calls it: `input { field … }`, and
      # a flow's renames.
      def self.check_input(name)
        return unless RESERVED_FOR_INPUTS.include?(name)

        raise ArgumentError, "no input may be called #{name}: Pinky keeps that name for call options"
      end
    end
  end
end
