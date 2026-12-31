# frozen_string_literal: true

require "pinky/internal/prover"

# The operations on integers that the prover translates, and how to compare each with Ruby.
module Translations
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

  SMALL = (-4..4).to_a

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
    when SymbolicInteger then result(with_values(StandIn.instance_method(:pinky_term).bind_call(value), known))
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
