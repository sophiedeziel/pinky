# frozen_string_literal: true

require "minitest/autorun"
require_relative "../support/translations"

# The same as TranslationTest, when one of the two values is known. In a file of its own, so that the two run at the same
# time.
class TranslationWithAKnownValueTest < Minitest::Test
  include Translations

  OPERATIONS.each do |name, operation|
    define_method(:"test_#{name}_with_one_known_value_answers_as_ruby_does") do
      [*-2..2, 7, -(2**64), random].each do |known|
        others = [*SMALL, 2**64, random, random].map { |other| [other] }
        assert_same_as_ruby(others, ->(a) { operation.call(a, known) })
        assert_same_as_ruby(others, ->(b) { operation.call(known, b) })
      end
    end
  end
end
