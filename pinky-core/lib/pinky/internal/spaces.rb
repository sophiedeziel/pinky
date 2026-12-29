# frozen_string_literal: true

module Pinky
  module Internal
    # What a space is when Pinky asks whether a text is blank. This is the one place that says it.
    #
    # A text is blank when `text.strip.match?(Spaces::ONLY)`: after `strip`, only characters of Spaces::ALL are left, or
    # none. `strip` also takes the NUL, which isn't a space, from either end, along with the ASCII spaces. So a NUL counts
    # there, as in "\0\u00A0" or "\u00A0 \0", and not between two other spaces, as in "\u00A0\0\u00A0".
    module Spaces
      # [[:space:]] as Ruby reads it in UTF-8 text: these 25 characters, and no other. U+200B, U+180E and U+FEFF aren't
      # among them. A test holds this list to what Ruby matches.
      ALL = [
        "\t", "\n", "\v", "\f", "\r", " ", "\u0085", "\u00A0", "\u1680",
        "\u2000", "\u2001", "\u2002", "\u2003", "\u2004", "\u2005", "\u2006", "\u2007", "\u2008", "\u2009", "\u200A",
        "\u2028", "\u2029", "\u202F", "\u205F", "\u3000"
      ].freeze
      # Nothing but those.
      ONLY = /\A[[:space:]]*\z/
    end
  end
end
