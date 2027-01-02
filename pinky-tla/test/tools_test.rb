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

    assert_no_answer(/naturals\.tla has a module with the name of a module or a class that comes with TLC or Pinky/) { run_with(TLA::Tools::JAR) }
    File.delete(path("naturals.tla"))
    write("Pinky.tla", "")
    assert_no_answer(/Pinky\.tla has a module with the name/) { run_with(TLA::Tools::JAR) }
  end

  # Its definitions would be those of TLC's Java class of that name.
  def test_a_file_named_as_a_class_of_tlc_is_refused
    write("TransitiveClosure.tla", "")

    assert_no_answer(/TransitiveClosure\.tla has a module with the name/) { run_with(TLA::Tools::JAR) }
    File.delete(path("TransitiveClosure.tla"))
    write("Other.tla", "---- MODULE Other ----\n---- MODULE TransitiveClosure ----\n====\n====\n")
    assert_no_answer(/Other\.tla has a module with the name/) { run_with(TLA::Tools::JAR) }
    write("Other.tla", "---- MODULE Other ----\n---- MODULE Closure ----\n====\n====\n")
    assert_equal "ran\n", run_with(TLA::Tools::JAR).out
  end

  # TLC runs it in place of the spec's own definitions. With tlc2/overrides/TLCOverrides.class it doesn't even say so.
  def test_java_code_beside_the_spec_is_refused
    { "A.class" => "A.class", "B.CLASS" => "B.CLASS", "tlc2/overrides/TLCOverrides.class" => "tlc2" }.each do |file, named|
      write(file, "")
      assert_no_answer(%r{/#{named} can hold Java code}) { run_with(TLA::Tools::JAR) }
      FileUtils.rm_r(path(named))
    end
    write("notes/A.class", "")
    write("A.jar", "")
    assert_equal "ran\n", run_with(TLA::Tools::JAR).out
  end

  # Those that the jar's manifest names.
  def test_another_jar_beside_tlc_is_refused
    FileUtils.mkdir(path("tools"))
    FileUtils.cp(TLA::Tools::JAR, path("tools"))
    assert_equal "ran\n", run_with(path("tools/tla2tools.jar")).out

    write("tools/CommunityModules-deps.jar", "")
    assert_no_answer(/CommunityModules-deps\.jar is beside TLC/) { run_with(path("tools/tla2tools.jar")) }
  end

  def test_every_module_and_class_in_the_jar_is_known
    inside = File.binread(TLA::Tools::JAR)
    modules = inside.scan(%r{tla2sany/StandardModules/(\w+)\.tla}).flatten.uniq

    assert_equal modules.sort, TLA::Tools::STANDARD.sort
    assert_equal (inside.scan(%r{tlc2/module/(\w+)\.class}).flatten.uniq - modules).sort, TLA::Tools::CLASSES.sort
  end

  def test_a_program_that_takes_too_long_is_no_answer
    tools = TLA::Tools.new(pretend("exit 1"))

    assert_no_answer(/was stopped after 1 s,.*\nNext: give it fewer values to try in the \.cfg, or more time\.\z/) { stopped_at_once { tools.run("some.Program", write("A.tla", ""), timeout: 1) { [] } } }
  end

  # SANY reads no .cfg, so fewer values wouldn't help it: it is slow on a busy machine.
  def test_sany_that_takes_too_long_says_the_machine_may_be_busy
    tools = TLA::Tools.new(pretend("exit 1"))

    assert_no_answer(/\Atla2sany\.SANY was stopped after 1 s,.*\nNext: run this again when the machine is less busy\.\z/) do
      stopped_at_once { tools.run("tla2sany.SANY", write("A.tla", ""), timeout: 1) { [] } }
    end
  end

  def test_the_gem_ships_the_jar_with_its_licences_and_needs_the_core_at_its_own_version
    folder = File.expand_path("..", __dir__)
    gem = Gem::Specification.load("#{folder}/pinky-tla.gemspec")

    assert_equal [], Dir["tla2tools/**/*", "LICENSE", base: folder].select { |file| File.file?("#{folder}/#{file}") } - gem.files
    assert_equal Gem::Requirement.new("= #{Pinky::VERSION}"), gem.runtime_dependencies.find { |needed| needed.name == "pinky-core" }.requirement
    assert_equal File.read("#{folder}/../LICENSE"), File.read("#{folder}/LICENSE")
  end
end
