# frozen_string_literal: true

require "pp" # adds methods to every object, which are asked too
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

  private

  def random = rand(-(10**rand(1..25))..10**rand(1..25))

  def assert_same_as_ruby(inputs, operation)
    unknowns = %i[a b].first(operation.arity)
    paths = Exploration.paths(*unknowns, &operation)
    in_z3(paths, inputs.map { |values| unknowns.zip(values).to_h }).zip(inputs) do |answers, values|
      assert_equal [in_ruby(operation, values)], answers, "with #{values.inspect}"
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
