# frozen_string_literal: true

require "digest"
require "zlib"
require_relative "programs"

# support/specs/Values.tla, read from what SANY gave for it, so that no test here starts Java to read it. To record it again,
# after a change to it: RECORD=1.
module Evaluating
  include Programs

  SPECS = File.join(__dir__, "specs")
  VALUES = "#{SPECS}/Values.tla"
  RECORDED = "#{SPECS}/Values.xml.gz"
  Evaluator = TLA::Evaluator
  Values = Evaluator::Values

  # Values.tla and the modules that it uses.
  FILES = %w[Values ValuesShared ValuesDeepest ValuesBetween FormsPasses].freeze

  # What was recorded is of these files.
  def self.fingerprint = Digest::SHA256.hexdigest([*FILES, "pinky/Pinky"].map { |name| File.read("#{SPECS}/#{name}.tla") }.join)

  def self.spec
    @spec ||= begin
      java = TLA::Java.find if ENV["RECORD"]
      record(java) if java
      stored = Zlib::GzipReader.open(RECORDED) { |file| [file.comment, file.read] }
      raise "Values.tla changed since it was recorded.\nNext: run this file once with RECORD=1 and a Java." if stored.first != fingerprint

      sany = Object.new
      sany.define_singleton_method(:xml) { |*, **| stored.last }
      sany.define_singleton_method(:library) { "#{SPECS}/pinky" }
      TLA::Reader.new(nil, sany:).read(VALUES)
    end
  end

  def self.record(java)
    xml = TLA::SANY.new(java, tools: TLA::Tools.new(java, library: "#{SPECS}/pinky")).xml(VALUES)
    Zlib::GzipWriter.open(RECORDED) do |file|
      file.comment = fingerprint
      file.mtime = 1
      file.write(xml)
    end
  end

  ONE = Pinky::Internal.id(Pinky::Aggregate, 1)
  TWO = Pinky::Internal.id(Pinky::Aggregate, 2)

  def set(*values) = Values::Group.of(values)
  def map(pairs) = Values::Function.new(pairs)
  def record(**fields) = map(fields.transform_keys(&:to_s))

  NUMBERS = [-7, -1, 0, 1, 2, 5].freeze

  # A set made of two others, where no member of it is asked for.
  UNIONS = %w[UnionWithin UnionInSubsets UnionInFunctions UnionBoth UnionWithout UnionMember UnionField].freeze

  # Each definition with many values.
  def calls
    pairs = NUMBERS.product(NUMBERS)
    truths = [true, false]
    sets = [set, set(1), set(1, 2), set(2, 3), set(5, 2, 1)]
    maps = [map({}), map(1 => 2), map(1 => 3, 2 => 4), map(ONE => 1), map(ONE => 2, TWO => 5)]
    boats = [1, 2].map { |aboard| record(capacity: 3, aboard:) }
    [
      *%w[Plus Minus Times Less More AtMost AtLeast Same Differs Case].product(pairs).map(&:flatten),
      *%w[Div Mod Guarded Skipped Unasked UnaskedToo].product(NUMBERS.product([1, 2, 3, 5])).map(&:flatten), *[0, -2].product(%w[Guarded Skipped Unasked]).map { |b, name| [name, 5, b] },
      *%w[Taken FromTwoLevels Negative Let Nested InInt InNat FromTwo].product(NUMBERS), ["NoOther", 1], ["NoOther", 2],
      *%w[And Or Implies Same Differs].product(truths.product(truths)).map(&:flatten), ["Not", true], ["Not", false],
      ["And", false, 1], ["Or", true, 1], ["Implies", false, 1], *truths.map { |one| ["If", one, 1, "a"] },
      *["", "a", "é b"].product(["", "a"]).map { |one, other| ["Same", one, other] }, ["Length", ""], ["Length", "é b"], ["InText", "a"],
      *pairs.flat_map { |a, b| [["InRange", 1, a, b], ["Range", a, b], ["Members", a, b]] }, *%w[Union Both Without Within Same].product(sets, sets),
      *%w[In NotIn].product([1, 3], sets), *%w[Subsets Pairs].product(sets), *sets.product(sets).map { |one, other| ["InSubsets", one, other] }, *%w[Every Some Function].product(sets, [0, 1, 5]),
      ["Same", ONE, ONE], ["Same", ONE, TWO], ["In", ONE, set(TWO)], ["In", ONE, set(TWO, ONE)], ["Without", set(ONE, TWO), set(ONE)],
      ["Record", 1, 2], ["Capacity", record(capacity: 3, aboard: 1)], ["Empty"], ["Maps", ONE, 2], ["AllFunctions"], ["AllRecords"],
      *[record(capacity: 3, aboard: 0), record(capacity: 4, aboard: 0), record(capacity: 3, aboard: -1), record(capacity: 3), record(capacity: 3, aboard: 1, more: 1)].map { |one| ["Records", one] },
      *[map(1 => 0, 2 => 9), map(1 => 0), map(1 => 0, 2 => -1), map(1 => 0, 2 => 1, 3 => 1)].map { |one| ["Functions", one] },
      *[[0, 0], [0, 1], [0, 2], [1, 2], [2, 1], [3, 4], [4, 3], [0, 4]].flat_map { |a, b| [["Over", maps[a], maps[b]], ["Same", maps[a], maps[b]]] },
      *maps.map { |one| ["Domain", one] }, ["Apply", maps[4], TWO], ["Apply", record(a: 1), "a"], ["Boards", map(ONE => boats[0], TWO => boats[1]), TWO], ["Twice", maps[2], 2], ["Fields", boats[0], 7],
      ["NestedAt", map(ONE => boats[0], TWO => boats[1]), TWO], *%w[AtInLet AtInQuantifier AtInFunction].product([map(1 => 1), map(1 => 3, 2 => 4)], [1]), ["AtInPath", map(1 => 2), map(1 => 5, 2 => 6), 1],
      *UNIONS.product([set, set(1)], [set, set(1), set(2)]), ["UnionEndless", set("a")], ["UnionEndless", set(1)], ["UnionOfRange", 5, 2, set("a")], ["UnionOfRange", 1, 2, set(9)], ["InRange", "a", 5, 2]
    ]
  end

  # What the definition called `name` comes to with these values.
  def evaluate(name, *given, before: {}, after: {})
    definition = Evaluating.spec.root.definitions.find { |one| one.name == name } or flunk "no #{name} in Values.tla"
    assert_equal definition.parameters.size, given.size, name
    Evaluator.new(Evaluating.spec, constants: { "One" => ONE, "Two" => TWO })
             .evaluate(definition.body, before:, after:, given: definition.parameters.zip(given).to_h)
  end

  def assert_unevaluated(words, name, *given, **)
    error = assert_raises(Evaluator::Unevaluated, "#{name}(#{given.join(", ")})") { evaluate(name, *given, **) }
    assert_match(words, error.message)
    error
  end

  # A value as TLA+ writes it.
  def written(value)
    case value
    when ONE then "One"
    when TWO then "Two"
    when String then value.inspect
    when true, false then value.to_s.upcase
    when Values::Group then "{#{value.list.map { |one| written(one) }.join(", ")}}"
    when Values::Function then value.pairs.empty? ? "<<>>" : "(#{value.pairs.map { |key, one| "#{written(key)} :> #{written(one)}" }.join(" @@ ")})"
    else value.negative? ? "(#{value})" : value.to_s
    end
  end
end
