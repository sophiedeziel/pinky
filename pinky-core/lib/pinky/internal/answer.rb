# frozen_string_literal: true

module Pinky
  module Internal
    # What every call returns: a value or a refusal (RFC 0008, "Calling an app"). The other one is nil.
    Answer = Data.define(:value, :refusal) do
      # @implements Answer
      # escape: Ruby's own signature of Data doesn't know the fields.
      def initialize(value: nil, refusal: nil) = super(value: value&.freeze, refusal:) # steep:ignore UnexpectedKeywordArgument

      def ok? = refusal.nil?

      # What a person sees at the console. pretty_print is what irb uses, as for Refusal.
      # escape: Steep knows no method of a type that only an app's signatures name.
      def inspect = refusal ? refusal.inspect : "ok #{value.inspect}" # steep:ignore NoMethod
      alias_method :to_s, :inspect
      def pretty_print(printer) = printer.text(inspect)
    end
  end
end
