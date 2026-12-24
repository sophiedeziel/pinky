# frozen_string_literal: true

module Pinky
  module Internal
    # What an app may call its inputs, its refusals and its rules.
    module Names
      # Reserved for call options, such as a call's identity, under `pinky:` (RFC 0008, "The DSL").
      RESERVED_FOR_INPUTS = %i[pinky].freeze

      # Pinky's own refusal codes. All the others belong to the app (RFC 0008, "Calling an app").
      PINKY_REFUSALS = %i[invalid_input not_found].freeze

      # Raises if no input may be called `name`. Every place that names an input calls it: `input { field … }`, and
      # a flow's renames.
      def self.check_input(name)
        return unless RESERVED_FOR_INPUTS.include?(name)

        raise ArgumentError, "no input may be called #{name}: Pinky keeps that name for call options"
      end

      # Raises if an app's guard, rule or machine may not refuse with `code`.
      def self.check_refusal(code)
        raise ArgumentError, "refusal: is a Symbol, got #{code.inspect}" unless code.is_a?(Symbol)
        return unless PINKY_REFUSALS.include?(code)

        raise ArgumentError, "refusal: #{code.inspect} is Pinky's own code: name the reason in the words of the domain"
      end

      # The name of an aggregate's id: `:pass_id` for `Passes::Pass` (RFC 0008, "The DSL").
      def self.id_of(aggregate) = :"#{words(aggregate).tr(" ", "_")}_id"

      # A class's own name in words: "order line" for `Orders::OrderLine`.
      def self.words(kind)
        raise ArgumentError, "#{kind} needs a name: write it as class Name < …" unless kind.name

        kind.name.split("::").last.gsub(/([A-Z]+)([A-Z][a-z])|([a-z\d])([A-Z])/, '\1\3 \2\4').tr("_", " ").downcase
      end

      # Raises unless `sentence` can name a guard or a rule, which are known by their sentences (RFC 0008).
      def self.check_sentence(sentence)
        return if sentence.is_a?(String) && !sentence.strip.empty?

        raise ArgumentError, "a guard or a rule starts with a sentence that says it, got #{sentence.inspect}"
      end
    end
  end
end
