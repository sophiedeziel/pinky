# frozen_string_literal: true

require "digest"
require "zlib"
require_relative "programs"

# support/specs/contents/Rides.tla and what it uses, read from what SANY gave for it, so that no test starts Java for each of its
# cases. To record it again, after a change to one of the files: RECORD=1.
module Catalogue
  include Programs

  FOLDER = File.join(__dir__, "specs/contents")
  LIBRARY = File.join(__dir__, "specs/pinky")
  RECORDED = "#{FOLDER}/Rides.xml.gz"
  # The first case in Rides.tla. What comes before is a spec that is right.
  FIRST_CASE = "Rule_not_some"

  def self.fingerprint = Digest::SHA256.hexdigest([*Dir["#{FOLDER}/*.tla"].sort, "#{LIBRARY}/Pinky.tla"].map { |file| File.read(file) }.join)

  def self.spec
    @spec ||= begin
      record if ENV["RECORD"]
      comment, xml = Zlib::GzipReader.open(RECORDED) { |file| [file.comment, file.read] }
      raise "A spec in #{FOLDER} changed since it was recorded.\nNext: run this file once with RECORD=1 and a Java." if comment != fingerprint

      sany = Object.new
      sany.define_singleton_method(:xml) { |*, **| xml }
      sany.define_singleton_method(:library) { LIBRARY }
      TLA::Reader.new(nil, sany:).read("#{FOLDER}/Rides.tla")
    end
  end

  def self.record
    java = TLA::Java.find
    xml = TLA::SANY.new(java, tools: TLA::Tools.new(java, library: LIBRARY)).xml("#{FOLDER}/Rides.tla")
    Zlib::GzipWriter.open(RECORDED) do |file|
      file.comment = fingerprint
      file.mtime = 1
      file.write(xml)
    end
  end

  # What Contents says of the right spec with these cases. `instead` puts one in the place of a definition of the right spec, under
  # its name, and `required` are those of the requirements file, which is left out without any. The block can change the whole spec.
  def contents(*cases, instead: {}, required: [])
    all = Catalogue.spec.root.definitions
    assumptions = Catalogue.spec.root.assumptions.select { |one| one.name.nil? || cases.include?(one.name) }
    cases -= assumptions.map(&:name)
    right = all.take_while { |one| one.name != FIRST_CASE }
    named = ->(name) { all.find { |one| one.name == name } || flunk("no #{name} in Rides.tla") }
    definitions = right.map { |one| instead.key?(one.name) ? named.(instead[one.name]).with(name: one.name) : one }
    root = Catalogue.spec.root.with(assumptions:, definitions: definitions + cases.map(&named), instances: required.empty? ? [] : Catalogue.spec.root.instances)
    modules = Catalogue.spec.modules.merge("Rides" => root)
    file = modules.delete("RidesRequirements")
    modules["RidesRequirements"] = file.with(definitions: file.definitions.select { |one| required.include?(one.name) }) if required.any?
    spec = Catalogue.spec.with(modules:)
    TLA::Contents.of(block_given? ? yield(spec) : spec)
  end

  # The right spec with this case as its Spec.
  def with_spec(name, *, required: [])
    contents(name, *, required:) { |spec| as_spec(spec, name) }
  end

  def as_spec(spec, name) = change(spec) { |one| one.name == name ? one.with(name: "Spec") : one }

  # The spec without its own definition `name`: the requirements have it, and there it is their `from`.
  def from_requirements(spec, from, name, instances:)
    spec = change(spec) { |one| one unless one.name == name }
    file = spec.modules["RidesRequirements"]
    file = file.with(definitions: file.definitions.map { |one| one.name == from ? one.with(name:) : one })
    spec.with(modules: spec.modules.merge("Rides" => spec.root.with(instances:), "RidesRequirements" => file))
  end

  # The spec with what the block makes of each definition of its own module.
  def change(spec)
    spec.with(modules: spec.modules.merge("Rides" => spec.root.with(definitions: spec.root.definitions.filter_map { |one| yield one })))
  end

  def item(contents, name) = contents.items.find { |one| one.name == name } || flunk("no #{name}")
  def uses(contents, *names) = names.map { |name| item(contents, name).uses }
  def cases(start) = Catalogue.spec.root.definitions.map(&:name).select { |name| name.start_with?(start) }
end
