# frozen_string_literal: true

module Pinky
  module Internal
    # The normal answer "no": a code for programs, a sentence for people, and what they may do next (RFC 0004).
    # Nothing changed.
    Refusal = Data.define(:code, :message, :next)
  end
end
