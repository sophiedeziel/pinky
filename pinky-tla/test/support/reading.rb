# frozen_string_literal: true

require_relative "programs"

# Reads specs for ReaderTest and ReaderNamesTest, and writes what was read in one line.
module Reading
  include Programs

  SPECS = File.join(__dir__, "specs")
  RECORDED = "#{SPECS}/Forms.xml.gz"

  # An expression in one line: a name, a number or a text as it is, and anything else as (form value parts).
  def written(expression)
    value = expression.value
    parts = expression.parts.map { |part| written(part) }
    case expression.form
    when :number, :text then return value.inspect
    when :constant, :variable, :parameter then return value
    when :primed then return "#{value}'"
    when :operator then return "(#{[value, *parts].join(" ")})"
    end
    inside = expression.definitions.map { |inner| "#{inner.name}(#{inner.parameters.join(" ")})=#{written(inner.body)}" }
    named = value.is_a?(Array) ? "[#{value.join(" ")}]" : value
    "(#{[expression.form, named, *inside, *parts].compact.join(" ")})"
  end

  # What SANY gave for support/specs/Forms.tla, read now.
  def read_recorded = TLA::Reader.new(pretend("gunzip -c #{RECORDED.inspect}")).read("#{SPECS}/Forms.tla")

  # The same, read once for all the tests of a file. Each test gets a copy of its own, so none can change another's.
  def recorded = Marshal.load(Reading.once { Marshal.dump(read_recorded) })
  def self.once = @once ||= yield
  def self.forget = @once = nil

  def definition(spec, name) = spec.root.definitions.find { |one| one.name == name }

  # Reads a spec with this body, from what a real SANY answered (RecordedJava).
  def read(java, body, start: "EXTENDS Integers, Sequences, FiniteSets, TLC\nVARIABLES x, y")
    write("Ferry.tla", "---- MODULE Ferry ----\n#{start}\n#{body}\n====\n")
    TLA::Reader.new(java).read(path("Ferry.tla"))
  end
end
