# frozen_string_literal: true

module Pinky
  module Internal
    # The normal answer "no": a code for programs, a sentence for people, and what they may do next (RFC 0004).
    # Nothing changed.
    Refusal = Data.define(:code, :message, :next) do
      # @implements Refusal

      # What a person sees at the console.
      def inspect = "refused #{code.inspect}: #{message}#{" (Next: #{self.next})" if self.next}"
      alias_method :to_s, :inspect

      # irb prints with pp, which would list the fields of a Data.
      def pretty_print(printer) = printer.text(inspect)
    end
  end
end
