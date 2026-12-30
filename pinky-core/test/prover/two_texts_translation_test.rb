# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/prover"

# The same as TextTranslationTest, for two unknown texts that are compared with each other.
class TwoTextsTranslationTest < Minitest::Test
  include Pinky::Internal::Prover

  # Empty, blank in each way, one letter written in two ways, and texts of one length.
  TEXTS = ["", " ", "\0", "\t", "\u00A0", "\u3000", "  ", " \0", "\0\u00A0", "a", "A", "b", "ab", "é", "e\u0301", "\u00C5", "\u212B", "inbox", "inbox ", "日本", "🚢"].flat_map do |text|
    [text, *(text.encode("US-ASCII") if text.ascii_only?)]
  end.freeze

  def paths(&code)
    Exploration.paths(:length, :characters, :other_length, :other_characters) do |length, characters, other_length, other_characters|
      code.call(SymbolicText.new(length, characters), SymbolicText.new(other_length, other_characters))
    end
  end

  # The path of each pair of real texts, and only that one, gives Ruby's answer.
  def assert_as_ruby(&code)
    paths = paths(&code)
    TEXTS.product(TEXTS) do |one, other|
      values = { length: one.length, characters: SymbolicText.number(one), other_length: other.length, other_characters: SymbolicText.number(other) }
      taken = paths.select { |path| path.conditions.all? { |condition| holds(condition, values) } }
      assert_equal [code.call(one, other)], taken.map { |path| path.outcome.value }, [one, one.encoding, other, other.encoding].inspect
    end
  end

  def holds(term, values)
    case term
    in Term::Unknown(name:) then values.fetch(name)
    in Term::Constant(value:) then value
    in Term::Application(function:, arguments:)
      all = arguments.map { |argument| holds(argument, values) }
      left, right = all
      { and: -> { all.all? }, or: -> { all.any? }, not: -> { !left }, "=": -> { left == right }, "<": -> { left < right },
        mod: -> { left % right }, abs: -> { left.abs }, "<=": -> { left <= right } }.fetch(function).call
    end
  end

  def test_two_texts_compared_answer_as_ruby_does
    assert_as_ruby { |one, other| one == other }
    assert_as_ruby { |one, other| [one != other, one === other, other == one] }
    assert_as_ruby { |one, other| [[other].include?(one), [one, other].count(one), [one, other].index(other)] }
    assert_as_ruby do |one, other|
      case one
      when other then :same
      when String then :other
      end
    end
  end

  # What is known of one of them has to be true of the other, when they are equal.
  def test_what_else_is_asked_of_them_answers_as_ruby_does
    assert_as_ruby { |one, other| [one == other, one.empty?, other.empty?, one.length == other.length] }
    assert_as_ruby { |one, other| [one.strip.empty?, one == other, other.strip.empty?, one.match?(/\A[[:space:]]*\z/), other.match?(/\A[[:space:]]*\z/)] }
    assert_as_ruby { |one, other| [one == "inbox", other == "inbox", one == other, other == "ab"] }
    assert_as_ruby { |one, other| one.strip == "" && one == other }
  end

  # No question is asked, so there is one path.
  def test_a_text_compared_with_itself_is_equal
    assert_equal [true], paths { |one, _| one == one }.map { |path| path.outcome.value }
    assert_equal [false], paths { |one, _| one != one }.map { |path| path.outcome.value }
  end

  # The numbers of two empty texts say nothing, and the solver may choose any.
  def test_two_empty_texts_are_equal_whatever_the_solver_says_of_their_characters
    differ = paths { |one, other| one == other }.find { |path| path.outcome.value == false }

    refute(differ.conditions.all? { |condition| holds(condition, { length: 0, characters: 5, other_length: 0, other_characters: -8 }) })
  end

  def test_what_strip_leaves_is_compared_with_no_unknown_text
    [->(one, other) { one.strip == other }, ->(one, other) { one == other.strip }, ->(one, other) { one.strip == other.strip }, ->(one, _) { one.strip == one },
     ->(one, other) { one.eql?(other) }, ->(one, other) { one.equal?(other) }, ->(one, other) { { one => 1 }[other] }, ->(one, other) { [one, other].uniq },
     ->(one, other) { one <=> other }, ->(one, other) { one.include?(other) }].each_with_index do |code, at|
      assert_includes paths(&code).map { |path| path.outcome.class }, NoTranslation, "no. #{at}"
      assert_empty paths(&code).map(&:outcome).grep(Returned), "no. #{at}"
    end
  end

  def test_a_text_that_was_kept_from_another_path_is_compared_with_nothing
    kept = nil
    found = paths do |one, other|
      kept ||= one
      other.length > 3 ? kept == other : other == kept
    end

    assert_includes found.map { |path| path.outcome.class }, NoTranslation
    assert(found.map(&:outcome).grep(NoTranslation).any? { |failure| failure.reason.include?("keeps an unknown value") })
  end
end
