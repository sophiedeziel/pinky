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
  FILES = %w[Values ValuesShared ValuesDeepest FormsPasses].freeze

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
