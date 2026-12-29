# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/prover"

# In a file of its own, because it makes a text of every character of Unicode. The memory that Ruby keeps for them makes
# each later proof in the same process several times slower.
class UnicodeTranslationTest < Minitest::Test
  include Pinky::Internal::Prover

  # The one spelling of "blank" that counts every Unicode space.
  SPACES = /\A[[:space:]]*\z/

  # Every character of Unicode, against the seven that `strip` takes.
  def test_which_characters_are_blank
    blank = [*0..0xD7FF, *0xE000..0x10FFFF].map { |code| [code].pack("U") }.select { |text| SymbolicText.number(text).negative? }
    assert_equal ["\0", "\t", "\n", "\v", "\f", "\r", " "], blank
  end

  def test_the_list_of_spaces_is_every_character_that_ruby_matches
    every = [*0..0xD7FF, *0xE000..0x10FFFF].map { |code| [code].pack("U") }

    assert_equal every.grep(/\A[[:space:]]\z/), Pinky::Internal::Spaces::ALL
    assert_equal Pinky::Internal::Spaces::ONLY, SPACES
  end

  # Every character of Unicode, against plain Ruby, so that a later Ruby with another idea of a space is followed too.
  def test_which_characters_are_spaces
    every = [*0..0xD7FF, *0xE000..0x10FFFF].map { |code| [code].pack("U") }
    spaces = every.select { |text| SymbolicText.number(text).abs % 3 == 2 }
    assert_equal every.grep(SPACES), spaces
    assert_empty ["\u00A0", "\u2003", "\u3000"] - spaces
    refute_includes spaces, "\0"
  end
end
