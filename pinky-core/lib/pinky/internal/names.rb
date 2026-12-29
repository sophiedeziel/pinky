# frozen_string_literal: true

require "did_you_mean/spell_checker"

module Pinky
  module Internal
    # What an app may call its inputs, its refusals and its rules.
    module Names
      # Reserved for call options, such as a call's identity, under `pinky:` (RFC 0008, "The DSL").
      RESERVED_FOR_INPUTS = %i[pinky].freeze

      # Pinky's own refusal codes. All the others belong to the app (RFC 0008, "Calling an app").
      PINKY_REFUSALS = %i[invalid_input not_found].freeze

      # Ruby's own words, which can't name a value of a block or of a method.
      RUBYS = %w[alias and begin break case class def do else elsif end ensure false for if in module next nil not or redo rescue retry return
                 self super then true undef unless until when while yield].freeze

      # Raises if no input may be called `name`. Every place that names an input calls it: `input { field … }`, and
      # a flow's renames.
      def self.check_input(name)
        return unless RESERVED_FOR_INPUTS.include?(name)

        Internal.misdeclared "no input may be called #{name}: Pinky keeps that name for call options",
                             "give the input another name."
      end

      # Raises if an app's guard, rule or machine may not refuse with `code`.
      def self.check_refusal(code)
        unless code.is_a?(Symbol)
          Internal.misdeclared "refusal: is a Symbol, got #{code.inspect}",
                               "write the code as a Symbol, such as refusal: :full."
        end
        return unless PINKY_REFUSALS.include?(code)

        Internal.misdeclared "refusal: #{code.inspect} is Pinky's own code",
                             "name the reason in the words of the domain, such as refusal: :full."
      end

      # The one of `known` that `name` most likely misspells, or nil.
      def self.closest(name, known) = DidYouMean::SpellChecker.new(dictionary: known).correct(name.to_s).first&.to_sym

      # Says that `name` isn't a field, and which one was probably meant.
      def self.unknown(name, meant)
        written = name.is_a?(Symbol) ? name.name : name.inspect
        "#{written} is not known here#{". Did you mean #{meant}?" if meant}"
      end

      # The name of an aggregate's id: `:pass_id` for `Passes::Pass` (RFC 0008, "The DSL").
      def self.id_of(aggregate) = :"#{words(aggregate).tr(" ", "_")}_id"

      # A class's own name as a call writes it: `:board_with_pass` for `BoardWithPass` (RFC 0008, "The DSL").
      def self.snake(name) = name.to_s.gsub(/([A-Z]+)([A-Z][a-z])|([a-z\d])([A-Z])/, '\1\3_\2\4').downcase.to_sym

      # A class's own name in words: "order line" for `Orders::OrderLine`.
      def self.words(kind)
        unless kind.name
          Internal.misdeclared "#{kind} needs a name",
                               "write it as class Name < Pinky::Aggregate."
        end

        snake(kind.name.split("::").last).name.tr("_", " ")
      end

      # What an example calls the state of an aggregate, beside the input: "order_line, input".
      def self.state(kind)
        name = words(kind).tr(" ", "_")
        name == "input" || RUBYS.include?(name) ? "state" : name
      end

      # Raises unless `sentence` can name a guard or a rule, which are known by their sentences (RFC 0008).
      def self.check_sentence(sentence)
        return if sentence.is_a?(String) && !sentence.strip.empty?

        Internal.misdeclared "a guard or a rule starts with a sentence that says it, got #{sentence.inspect}",
                             "write the sentence first, as a String."
      end
    end
  end
end
