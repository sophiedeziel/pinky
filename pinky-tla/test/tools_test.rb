# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# The jar that comes with Pinky, and what stops it from being run.
class ToolsTest < Minitest::Test
  include Programs

  def run_with(jar) = TLA::Tools.new(pretend("echo ran"), jar:).run("some.Program", write("A.tla", ""), timeout: 30) { [] }

  def test_the_jar_that_comes_with_pinky_is_run
    assert_equal "ran\n", run_with(TLA::Tools::JAR).out
  end

  def test_a_jar_that_was_changed_or_is_missing_is_not_run
    changed = write("changed.jar", "#{File.binread(TLA::Tools::JAR)} ")

    [changed, path("missing.jar")].each { |jar| assert_no_answer(/so it wasn't run\.\nNext: run bundle pristine pinky-tla/) { run_with(jar) } }
  end

  def test_its_page_names_the_same_fingerprint
    assert_includes File.read(File.join(File.dirname(TLA::Tools::JAR), "README.md")), TLA::Tools::SHA256
  end

  # TLC would read this one, and `+` or Nat could mean anything.
  def test_a_file_named_as_a_module_of_tla_is_refused
    write("naturals.tla", "")

    assert_no_answer(/naturals\.tla takes the place of a module that comes with TLA\+ or Pinky/) { run_with(TLA::Tools::JAR) }
  end

  def test_every_module_in_the_jar_is_known
    inside = File.binread(TLA::Tools::JAR).scan(%r{tla2sany/StandardModules/(\w+)\.tla}).flatten.uniq

    assert_equal inside.sort, TLA::Tools::STANDARD.sort
  end

  def test_a_program_that_takes_too_long_is_no_answer
    tools = TLA::Tools.new(pretend("sleep 60"))

    assert_no_answer(/was stopped after 1 s,/) { tools.run("some.Program", write("A.tla", ""), timeout: 1) { [] } }
  end

  def test_the_gem_ships_the_jar_with_its_licences_and_needs_the_core_at_its_own_version
    folder = File.expand_path("..", __dir__)
    gem = Gem::Specification.load("#{folder}/pinky-tla.gemspec")

    assert_equal [], Dir["tla2tools/**/*", "LICENSE", base: folder].select { |file| File.file?("#{folder}/#{file}") } - gem.files
    assert_equal Gem::Requirement.new("= #{Pinky::VERSION}"), gem.runtime_dependencies.find { |needed| needed.name == "pinky-core" }.requirement
    assert_equal File.read("#{folder}/../LICENSE"), File.read("#{folder}/LICENSE")
  end
end
