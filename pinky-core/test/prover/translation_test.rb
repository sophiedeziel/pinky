# frozen_string_literal: true

require "pp" # adds methods to every object, which are asked too
require "minitest/autorun"
require_relative "../support/translations"

# Playing a counterexample again can't catch a translation error that hides a bug (RFC 0007, "Counterexamples"). So each
# operation is followed with unknown values, Z3 works out its answer for known ones, and Ruby has to agree.
class TranslationTest < Minitest::Test
  include Translations

  # The words of a value aren't an answer (Walk#write).
  NOT_OPERATIONS = %i[to_s inspect].freeze

  BOUNDARIES = [*-2..2, 5, -7, 2**31, -(2**62) - 1, 2**62, 2**64, -(10**30)].freeze

  OPERATIONS.each do |name, operation|
    define_method(:"test_#{name}_answers_as_ruby_does") do
      pairs = SMALL.product(SMALL) + BOUNDARIES.product(BOUNDARIES) + Array.new(60) { [random, random] }
      assert_same_as_ruby(pairs, operation)
    end
  end

  def test_every_operation_that_is_translated_is_compared_with_ruby
    assert_empty SymbolicInteger.public_instance_methods(false) - NOT_OPERATIONS - OPERATIONS.keys
  end

  def test_every_other_method_of_an_integer_has_no_translation
    others = Integer.public_instance_methods - SymbolicInteger.public_instance_methods(false) - Untranslated::SAFE
    not_yet = SymbolicInteger.const_get(:NOT_YET)
    assert_empty not_yet.keys - others
    assert_includes others, :**

    others.each do |name|
      outcomes = Exploration.paths(:x) { |x| x.public_send(name) }.map(&:outcome)
      assert_equal ["Integer##{name} #{not_yet.key?(name) ? "isn't translated yet" : "can't be translated for an unknown value"}"], outcomes.map(&:reason)
    end
  end

  def test_case_patterns_ranges_and_lists_answer_as_ruby_does
    assert_same_as_ruby(SMALL.map { |a| [a] }, lambda { |a|
      kind = case a
             when Integer then :integer
             else :other
             end
      size = case a
             when ..-2 then :low
             when -1..1 then :middle
             when 3 then :three
             else :high
             end
      [kind, size, [1, 2].include?(a), [a, 2].max, [a, 1, -1].sort, [3, a].sum]
    })
  end

  # Text of a known length, against the length the prover follows.
  def test_the_length_of_a_text_answers_as_ruby_does
    code = ->(text) { [text.length, text.size, text.empty?, text.length <= 2] }
    paths = Exploration.paths(:a) { |a| code.call(SymbolicText.new(a, a)) }
    inputs = ["", "a", "é", "héé", "👩‍👩‍👧"]
    in_z3(paths, inputs.map { |text| { a: text.length } }).zip(inputs) { |answers, text| assert_equal [code.call(text)], answers }
  end
end
