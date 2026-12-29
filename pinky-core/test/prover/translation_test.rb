# frozen_string_literal: true

require "timeout"
require "minitest/autorun"
require "pinky/internal/prover"

# Playing a counterexample again can't catch a translation error that hides a bug (RFC 0007, "Counterexamples"). So each
# operation is followed with unknown values, Z3 works out its answer for known ones, and Ruby has to agree.
class TranslationTest < Minitest::Test
  include Pinky::Internal::Prover

  OPERATIONS = {
    :+ => ->(a, b) { a + b },
    :- => ->(a, b) { a - b },
    :* => ->(a, b) { a * b },
    :/ => ->(a, b) { a / b },
    :% => ->(a, b) { a % b },
    :modulo => ->(a, b) { a.modulo(b) },
    :< => ->(a, b) { a < b },
    :> => ->(a, b) { a > b },
    :<= => ->(a, b) { a <= b },
    :>= => ->(a, b) { a >= b },
    :<=> => ->(a, b) { a <=> b },
    :== => ->(a, b) { a == b },
    :=== => ->(a, b) { a === b },
    :!= => ->(a, b) { a != b },
    :eql? => ->(a, b) { a.eql?(b) },
    :between? => ->(a, b) { a.between?(b, 5) },
    :clamp => ->(a, b) { a.clamp(b, 5) },
    :coerce => ->(a, b) { 7 - (a + b) }, # Ruby calls it when the known value comes first
    :-@ => ->(a, _) { -a },
    :+@ => ->(a, _) { +a },
    :abs => ->(a, _) { a.abs },
    :magnitude => ->(a, _) { a.magnitude },
    :zero? => ->(a, _) { a.zero? },
    :positive? => ->(a, _) { a.positive? },
    :negative? => ->(a, _) { a.negative? },
    :integer? => ->(a, _) { a.integer? },
    :class => ->(a, _) { a.class == Integer },
    :is_a? => ->(a, _) { [Integer, Numeric, Comparable, Float, String].map { |type| a.is_a?(type) } },
    :kind_of? => ->(a, _) { [Integer, Numeric, Comparable, Float, String].map { |type| a.kind_of?(type) } },
    :instance_of? => ->(a, _) { [Integer, Numeric].map { |type| a.instance_of?(type) } },
    :respond_to? => ->(a, _) { %i[+ abs upcase puts].map { |name| a.respond_to?(name) } }
  }.freeze

  # The words of a value aren't an answer (Walk#write).
  NOT_OPERATIONS = %i[to_s inspect].freeze

  SMALL = (-4..4).to_a
  BOUNDARIES = [*-2..2, 5, -7, 2**31, -(2**62) - 1, 2**62, 2**64, -(10**30)].freeze

  OPERATIONS.each do |name, operation|
    define_method(:"test_#{name}_answers_as_ruby_does") do
      pairs = SMALL.product(SMALL) + BOUNDARIES.product(BOUNDARIES) + Array.new(60) { [random, random] }
      assert_same_as_ruby(pairs, operation)
    end

    define_method(:"test_#{name}_with_one_known_value_answers_as_ruby_does") do
      [*-2..2, 7, -(2**64), random].each do |known|
        others = [*SMALL, 2**64, random, random].map { |other| [other] }
        assert_same_as_ruby(others, ->(a) { operation.call(a, known) })
        assert_same_as_ruby(others, ->(b) { operation.call(known, b) })
      end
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

  # Every character of Unicode, against the seven that `strip` takes.
  def test_which_characters_are_blank
    blank = [*0..0xD7FF, *0xE000..0x10FFFF].map { |code| [code].pack("U") }.select { |text| SymbolicText.number(text).negative? }
    assert_equal ["\0", "\t", "\n", "\v", "\f", "\r", " "], blank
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

  def test_two_texts_have_one_number_exactly_when_ruby_says_that_they_are_equal
    HELD.product(HELD) { |a, b| assert_equal a == b, SymbolicText.number(a) == SymbolicText.number(b), [a, a.encoding, b, b.encoding].inspect }
    HELD.each { |text| assert_equal text, SymbolicText.numbered(SymbolicText.number(text)) }
    [0, 1, -1, 2, 16, 0x1FF, 0x1FF61, -0x161, 0x120].each { |number| assert_includes [nil, ""], SymbolicText.numbered(number) }
  end

  # What Ruby's own objects do with an unknown value, in whatever way they are given it. Found `(x..100).size`, which gave
  # nil without asking.
  RECEIVERS = [7, 3.0, "a", [3, 7], { 7 => 1 }, 1..7, Set[1, 7], Integer].freeze
  FORMS = [->(r, m, x) { r.public_send(m, x) }, ->(r, m, x) { r.public_send(m, [x]) }, ->(r, m, x) { calls = 0; r.public_send(m) { (calls += 1) > 9 ? raise("enough") : x } }].freeze
  # They end or block the test, or give something else each time.
  IMPURE = %i[
    step cycle instance_eval instance_exec class_eval class_exec module_eval module_exec define_method alias_method
    undef_method remove_method attr attr_accessor attr_reader attr_writer include prepend extend const_missing
    shuffle shuffle! sample sum object_id __id__ hash inspect to_s methods display pp define_singleton_method
    public_class_method private_class_method public_constant private_constant deprecate_constant public_instance_method
    instance_method remove_class_variable class_variable_set const_set autoload set_temporary_name to_enum enum_for
    public_send send __send__ refinements pretty_inspect pretty_print_cycle infect_an_assertion reset
  ].freeze

  def test_what_ruby_does_with_an_unknown_value_is_never_a_wrong_answer
    verbose = $VERBOSE
    $VERBOSE = nil # Ruby warns about each method that ignores the block.
    compared = 0
    calls = RECEIVERS.flat_map do |receiver|
      names = (receiver.public_methods - IMPURE).reject { |name| name.end_with?("=") && name.match?(/\w/) }
      names.product(FORMS).map { |name, form| [receiver, name, form] }
    end
    ranges = [->(_, name, x) { (x..9).public_send(name) }, ->(_, name, x) { (1..x).public_send(name) }]
    calls += %i[size to_a sum min max count minmax].product(ranges).map { |name, form| [nil, name, form] }
    calls.each do |receiver, name, form|
      play = ->(x) { form.call(receiver.is_a?(Module) ? receiver : receiver.dup, name, x) }
      paths = Exploration.paths(:a, max_paths: 40, max_questions: 10, &play)
      [-1, 7].each do |value|
        paths.select { |path| path.conditions.all? { |condition| worked_out(condition, value) } }.each do |path|
          next if path.outcome.is_a?(NoTranslation)

          compared += 1
          assert_equal [plainly { play.call(value) }], [answer(path.outcome, value)],
                       "#{receiver.inspect}.#{name}, form #{FORMS.index(form)}, with #{value}"
        end
      end
    end
    assert_operator compared, :>, 2000
  ensure
    $VERBOSE = verbose
  end

  private

  def random = rand(-(10**rand(1..25))..10**rand(1..25))

  def assert_same_as_ruby(inputs, operation)
    unknowns = %i[a b].first(operation.arity)
    paths = Exploration.paths(*unknowns, &operation)
    in_z3(paths, inputs.map { |values| unknowns.zip(values).to_h }).zip(inputs) do |answers, values|
      assert_equal [in_ruby(operation, values)], answers, "with #{values.inspect}"
    end
  end

  def plainly
    simple(yield)
  rescue StandardError => e
    e.class
  end

  def answer(outcome, value) = outcome.is_a?(Raised) ? outcome.error.class : simple(outcome.value, value)

  # A result to compare: an unknown integer worked out for `value`, and anything that has no value of its own by its class.
  def simple(result, value = nil)
    case result
    when SymbolicInteger then worked_out(result.__send__(:term), value)
    when Integer, Float, Rational, Complex, String, Symbol, true, false, nil then result
    when Array, Set then result.to_a.map { |item| simple(item, value) }
    when Hash then result.to_a.map { |pair| simple(pair, value) }
    when Range then [simple(result.begin, value), simple(result.end, value)]
    else result.class
    end
  end

  def worked_out(term, value)
    case term
    in Term::Unknown then value
    in Term::Constant(value: known) then known
    in Term::Application(function:, arguments:)
      left, right = arguments.map { |argument| worked_out(argument, value) }
      case function
      when :div then left.div(right)
      when :mod then left % right
      when :"=" then left == right
      when :not then !left
      else right ? left.public_send(function, right) : -left
      end
    end
  end

  def in_ruby(operation, values)
    operation.call(*values)
  rescue ZeroDivisionError, ArgumentError => e
    [e.class, e.message]
  end

  # For each input, the outcomes of the paths it takes, worked out by Z3. There must be exactly one. It is a single
  # question, because thousands of them would take a minute.
  def in_z3(paths, inputs)
    @results = []
    outcomes = inputs.map do |known|
      paths.map { |path| [result(taken(path, known)), outcome(path.outcome, known)] }
    end
    model = Solver.open { |solver| solver.ask(@results, @results.each_index.to_a) }.model
    outcomes.map do |of_input|
      of_input.filter_map { |taken, outcome| [read(outcome, model)] if model.fetch(taken.index) == 1 }.flatten(1)
    end
  end

  Result = Data.define(:index)

  def result(term)
    index = @results.size
    @results << Term.apply(:"=", Term::Unknown.new(index), term)
    Result.new(index)
  end

  def taken(path, known)
    path.conditions.reduce(Term::Constant.new(1)) do |yes, condition|
      Term.apply(:ite, with_values(condition, known), yes, Term::Constant.new(0))
    end
  end

  def outcome(outcome, known)
    case outcome
    in Returned(value:) then results_in(value, known)
    in Raised(error:) then [error.class, error.message]
    end
  end

  def results_in(value, known)
    case value
    when Array then value.map { |item| results_in(item, known) }
    when SymbolicInteger then result(with_values(value.__send__(:term), known))
    else value
    end
  end

  def read(outcome, model)
    case outcome
    when Array then outcome.map { |item| read(item, model) }
    when Result then model.fetch(outcome.index)
    else outcome
    end
  end

  def with_values(term, known)
    case term
    in Term::Unknown(name:) then Term::Constant.new(known.fetch(name))
    in Term::Constant then term
    in Term::Application(function:, arguments:)
      Term.apply(function, *arguments.map { |argument| with_values(argument, known) })
    end
  end
end
