# frozen_string_literal: true

require "timeout"
require "minitest/autorun"
require "pinky/internal/prover"

# The same as TranslationTest, for an unknown text.
class TextTranslationTest < Minitest::Test
  include Pinky::Internal::Prover

  # Blank or nearly, in Unicode's sense or only in Ruby's: `strip` takes the NUL and the ASCII spaces, and leaves U+0085,
  # U+00A0, U+200B, U+2003, U+3000 and U+FEFF.
  BLANKS = ["", " ", "   ", "\t", "\n", "\r\n", "\v", "\f", "\0", " \0", "\0 ", "\u0085", "\u00A0", "\u200B", "\u2003", "\u3000", " \u3000 ", "\uFEFF"].freeze
  KNOWN = ["inbox", " inbox", "inbox ", "Inbox", "inbo", "inbox\0", "archive", "a", "é", "e\u0301", "👩‍👩‍👧", "日本"].freeze
  ELSEWHERE = %w[US-ASCII ASCII-8BIT ISO-8859-1 ISO-8859-15 Windows-1252 Shift_JIS EUC-JP UTF-16LE UTF-16BE UTF-32LE].freeze

  class Loud < String
    def ==(_) = true
    def eql?(_) = true
    def strip = "loud"
    def empty? = false
    def length = 99
    def encoding = Encoding::UTF_7
  end

  # In each encoding both as the same characters and as the same bytes, when it has them.
  def self.texts
    given = BLANKS + KNOWN
    others = given.product(ELSEWHERE).flat_map do |text, name|
      [(text.encode(name) rescue nil), text.dup.force_encoding(name)].compact.select(&:valid_encoding?)
    end
    (given + others).uniq { |text| [text.encoding, text.b] }
  end
  TEXTS = texts.freeze
  # Those that a field can hold, so that an unknown text may be any of them.
  HELD = TEXTS.select { |text| Pinky::Internal::Value.utf8?(text) }.freeze

  # An unknown text, asked with every known one: the path of each real text gives Ruby's answer.
  def assert_texts_as_ruby(texts = HELD, &code)
    paths = Exploration.paths(:length, :characters) { |length, characters| code.call(SymbolicText.new(length, characters)) }
    texts.each do |text|
      values = { length: text.length, characters: SymbolicText.number(text) }
      taken = paths.select { |path| path.conditions.all? { |condition| holds(condition, values) } }
      assert_equal [code.call(text)], taken.map { |path| path.outcome.value }, "#{text.inspect} in #{text.encoding}"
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

  def test_a_text_compared_with_a_known_one_answers_as_ruby_does
    broken = ["\xFF", "inbox\xFF", "inbox".dup.force_encoding("UTF-7"), "".dup.force_encoding("UTF-16")]
    (TEXTS + broken + [Loud.new("inbox"), Loud.new(""), +"inbox"]).each do |known|
      assert_texts_as_ruby { |text| [text == known, text != known, text === known] }
      assert_texts_as_ruby { |text| [known == text, known != text, known === text] } unless known.is_a?(Loud)
    end
  end

  # Ruby notes whether a text is valid and all ASCII, and its == goes by the note, even when it is out of date.
  def test_a_known_text_with_an_outdated_note_has_no_translation
    cut = "inboxé".encode("ISO-8859-1").tap(&:valid_encoding?).tap { |text| text.slice!(-1) }
    refute_predicate cut, :ascii_only?

    [cut, "é".encode("Big5-HKSCS")].each do |known|
      [->(text) { text == known }, ->(text) { known == text }, ->(text) { [known].include?(text) }].each do |code|
        assert_equal [NoTranslation], Exploration.paths(:a, :b) { |a, b| code.call(SymbolicText.new(a, b)) }.map { |path| path.outcome.class }
      end
    end
    assert_match(/^Next: write the known text as a literal, or accept/, Exploration.paths(:a, :b) { |a, b| SymbolicText.new(a, b) == cut }.first.outcome.message)
  end

  def test_a_text_in_a_list_answers_as_ruby_does
    assert_texts_as_ruby { |text| %w[inbox archive].include?(text) }
    assert_texts_as_ruby { |text| ["inbox", "", "é", "é".encode("ISO-8859-1"), 3, nil, :a].include?(text) }
    assert_texts_as_ruby { |text| [%w[a inbox].index(text), %w[a a].count(text), %w[a é].any?(text), %w[a é].none? { |one| one == text }] }
    assert_texts_as_ruby do |text|
      case text
      when "inbox", "archive" then :known
      when "" then :empty
      when String then :other
      end
    end
  end

  def test_a_blank_text_answers_as_ruby_does
    assert_texts_as_ruby { |text| text.strip.empty? }
    assert_texts_as_ruby { |text| [text.strip == "", text.strip != "", "" == text.strip, "" != text.strip, text.strip.strip.empty?] }
    assert_texts_as_ruby { |text| [text.empty?, text.strip.empty?, text == " ", text == "inbox", text.length > 1, text == "\u3000"] }
    assert_texts_as_ruby(&:empty?)
  end

  # The one spelling of "blank" that counts every Unicode space.
  SPACES = /\A[[:space:]]*\z/

  # Blank to the pattern, to `strip`, to both or to neither, and each mixed with each.
  MIXED = ["", " ", "\0", "\v", "\f", "\u00A0", "\u0085", "\u2003", "\u3000", "\u180E", "\u200B", "\u001C", "a"].then { |some| some.product(some, some).map(&:join).uniq }.freeze

  def test_a_text_of_spaces_answers_as_ruby_does
    texts = (HELD + MIXED + MIXED.map { |text| text.encode("US-ASCII") if text.ascii_only? }.compact).uniq { |text| [text.encoding, text.b] }
    assert_texts_as_ruby(texts) { |text| [text.match?(SPACES), text.strip.empty?, text.empty?, text == " ", text == "\u00A0"] }
    assert_texts_as_ruby(texts) { |text| !text.match?(/\A[[:space:]]*\z/) }
    # tickoff trims what it stores, so what is left of a text answers too.
    assert_texts_as_ruby(texts) { |text| [text.strip.match?(SPACES), text.strip.empty?, text.match?(SPACES), text.length >= 2] }
    assert_texts_as_ruby(texts) { |text| text.strip.strip.match?(SPACES) }
  end

  # Where a NUL counts, which `strip` takes from either end, and what isn't a space at all.
  def test_which_texts_are_blank_after_strip
    blank = ["", " ", "\u00A0", "\0", "\0 ", " \0", "\0\u00A0", "\u00A0\0", "\0\u3000", "\u2003\0"]
    other = ["\u00A0\0\u00A0", "\u200B", "a"]
    (blank + other).each do |text|
      expected = blank.include?(text)
      assert_equal expected, text.strip.match?(SPACES), text.dump
      assert_texts_as_ruby([text]) { |unknown| unknown.strip.match?(SPACES) }
    end
  end

  def test_only_the_pattern_of_spaces_is_followed
    others = [/\A\s*\z/, /\A[[:space:]]+\z/, /\A[[:space:]]*\z/i, /\A[[:space:]]*\z/u, /^[[:space:]]*$/, /[[:space:]]*/, '\A[[:space:]]*\z']
    codes = others.map { |pattern| ->(text) { text.match?(pattern) } } +
            [->(text) { text.match?(SPACES, 0) }, ->(text) { text.strip.match?(SPACES, 0) }, ->(text) { text.match? }, ->(text) { text.strip.match? },
 ->(text) { text.strip.match?(/\A\s*\z/) }, ->(text) { text =~ SPACES }, ->(text) { SPACES.match?(text) },
             ->(text) { case text
                        when SPACES then true
                        end }]
    codes.each do |code|
      assert_equal [NoTranslation], Exploration.paths(:a, :b) { |a, b| code.call(SymbolicText.new(a, b)) }.map { |path| path.outcome.class }
    end
  end

  # String's own error says other words than one that Ruby raises for what stands for a text, and the code can read them.
  def test_match_with_the_wrong_arguments_stops_before_ruby_can_raise
    [->(text) { text.match?(*[]) }, ->(text) { text.strip.match?(*[]) }].each do |wrong|
      code = lambda do |text|
        wrong.call(text)
      rescue ArgumentError => e
        e.message
      end

      assert_equal [NoTranslation], Exploration.paths(:a, :b) { |a, b| code.call(SymbolicText.new(a, b)) }.map { |path| path.outcome.class }
    end
  end

  # What a subclass of Regexp or one pattern defines runs in the proof only if the prover calls it, and String#match?
  # never does. So none of these changes what is followed.
  def test_nothing_is_called_on_the_pattern
    hostile = Class.new(Regexp) do
      include Timeout # brings a private `timeout`
      %i[timeout method source options encoding == class frozen? is_a? instance_of?].each { |name| define_method(name) { |*| raise "called #{name}" } }
    end
    without = Class.new(Regexp) { undef_method :timeout }
    single = Regexp.new(SPACES.source)
    def single.timeout = raise("called timeout")

    [hostile.new(SPACES.source), without.new(SPACES.source), single].each do |pattern|
      assert_texts_as_ruby(["", " ", "\u00A0", "\0", "a"]) { |text| [text.match?(pattern), text.strip.match?(pattern)] }
    end
  end

  # `send` reaches the private methods too, so this branch added none that a String lacks.
  def test_the_pattern_adds_no_method_that_a_string_lacks
    %i[spaces? spaces leaves stripped_away nothing_left].each do |name|
      [SymbolicText, StrippedText].each { |type| refute type.method_defined?(name) || type.private_method_defined?(name), name }
    end
  end

  # No field holds one, so no app gets here (#123).
  def test_a_text_that_no_field_holds_has_no_number
    ["\xff", "a\xff", "ab".dup.force_encoding("UTF-16"), "ab".dup.force_encoding("UTF-7"), "a".encode("UTF-16LE"), "\u00e9".encode("ISO-8859-1")].each do |text|
      error = assert_raises(ArgumentError) { SymbolicText.number(text) }
      assert_match(/\Athe prover has no number for .*, in #{text.encoding}\.\nNext: give it a text in UTF-8\.\z/, error.message)
    end
    ["a".b, "a".encode("ISO-8859-1"), ""].each { |text| assert_equal SymbolicText.number(text.encode("UTF-8")), SymbolicText.number(text) }
  end

  def test_two_texts_have_one_number_exactly_when_ruby_says_that_they_are_equal
    HELD.product(HELD) { |a, b| assert_equal a == b, SymbolicText.number(a) == SymbolicText.number(b), [a, a.encoding, b, b.encoding].inspect }
    HELD.each { |text| assert_equal text, SymbolicText.numbered(SymbolicText.number(text)) }
    [0, 1, -1, 2, 16, 0x1FF, 0x1FF61, -0x161, 0x120].each { |number| assert_includes [nil, ""], SymbolicText.numbered(number) }
  end
end
