# frozen_string_literal: true

require "minitest/autorun"
require "shellwords"
require_relative "support/programs"

# The jar with TLC and SANY, which each machine installs (RFC 0031), and what stops it from being run. No test has the real
# one: a file of the tests stands for it, with its own fingerprint.
class ToolsTest < Minitest::Test
  include Programs

  def setup
    super
    @jar = write("tools/tla2tools.jar", "a jar")
  end

  def tools(jar: @jar, java: pretend("echo ran")) = TLA::Tools.new(java, jar:, sha256: Digest::SHA256.hexdigest("a jar"))
  def run_with(jar = @jar) = tools(jar:).run("some.Program", write("A.tla", ""), timeout: 30) { [] }

  def test_the_jar_with_the_right_fingerprint_is_run
    assert_equal "ran\n", run_with.out
  end

  def test_a_missing_jar_says_how_to_install_it
    missing = path("data/pinky/tla2tools-1.8.0/tla2tools.jar")
    message = assert_no_answer(/\Apnk needs TLA\+ Tools 1\.8\.0, and there is no #{Regexp.escape(missing)}\.\n/) { run_with(missing) }

    assert_includes message, "Next: run curl --fail --location --create-dirs --output #{missing.shellescape} " \
                             "https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar, or set PINKY_TLA2TOOLS to where the jar is."
  end

  def test_another_file_is_not_run_and_both_fingerprints_are_named
    changed = write("changed/tla2tools.jar", "a jar ")
    message = assert_no_answer(/\A#{Regexp.escape(changed)} isn't the TLA\+ Tools 1\.8\.0 that Pinky supports, so it wasn't run\. /) { run_with(changed) }

    assert_includes message, "Its SHA-256 is #{Digest::SHA256.hexdigest("a jar ")}, and Pinky needs #{Digest::SHA256.hexdigest("a jar")}.\n"
    assert_match(%r{\nNext: download it again with curl --fail --location --output \S+ https://github\.com/tlaplus/tlaplus/releases/download/v1\.8\.0/tla2tools\.jar\. If it is refused again, the release changed: }, message)
  end

  # The file that GitHub gives for v1.8.0 since 2026-12-31.
  def test_pinky_takes_the_one_file_of_the_release
    assert_equal "31fe0a81bb10c68f42b1a3fbfb9b3134122e866bfe6191869291b4d41a55191c", TLA::Tools::SHA256
    assert_equal "https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar", TLA::Tools::FROM
  end

  # The jar that is checked is the one that Java runs, though Java starts in the spec's folder.
  def test_a_relative_path_is_the_jar_of_the_folder_it_was_given_in
    write("spec/tools/tla2tools.jar", "a wrong jar")
    spec = write("spec/A.tla", "")
    java = pretend('echo "$*"')
    ran = ->(jar) { tools(jar:, java:).run("some.Program", spec, timeout: 30) { [] }.out }

    assert_includes Dir.chdir(@folder) { ran.("tools/tla2tools.jar") }, "-cp #{@jar} "
    assert_includes ran.(@jar), "-cp #{@jar} "
    Dir.chdir(path("spec")) { assert_no_answer(/isn't the TLA\+ Tools 1\.8\.0 that Pinky supports/) { ran.("tools/tla2tools.jar") } }
    assert_equal File.join(@folder, "tools/tla2tools.jar"), Dir.chdir(@folder) { TLA::Tools.jar(env: { "PINKY_TLA2TOOLS" => "tools/tla2tools.jar" }) }
  end

  def test_the_jar_is_where_pinky_tla2tools_says_or_in_the_data_folder
    assert_equal "/opt/tla/tla2tools.jar", TLA::Tools.jar(env: { "PINKY_TLA2TOOLS" => "/opt/tla/tla2tools.jar", "XDG_DATA_HOME" => "/data" })
    assert_equal "/data/pinky/tla2tools-1.8.0/tla2tools.jar", TLA::Tools.jar(env: { "PINKY_TLA2TOOLS" => "", "XDG_DATA_HOME" => "/data" })
    assert_equal File.join(Dir.home, ".local/share/pinky/tla2tools-1.8.0/tla2tools.jar"), TLA::Tools.jar(env: {})
    # A data folder that isn't a full path depends on where the check runs.
    assert_equal File.join(Dir.home, ".local/share/pinky/tla2tools-1.8.0/tla2tools.jar"), TLA::Tools.jar(env: { "XDG_DATA_HOME" => "data" })
  end

  # TLC would read this one, and `+` or Nat could mean anything.
  def test_a_file_named_as_a_module_of_tla_is_refused
    write("naturals.tla", "")

    assert_no_answer(/naturals\.tla has a module with the name of a module or a class that comes with TLC or Pinky/) { run_with }
    File.delete(path("naturals.tla"))
    write("Pinky.tla", "")
    assert_no_answer(/Pinky\.tla has a module with the name/) { run_with }
  end

  # Its definitions would be those of TLC's Java class of that name.
  def test_a_file_named_as_a_class_of_tlc_is_refused
    write("TransitiveClosure.tla", "")

    assert_no_answer(/TransitiveClosure\.tla has a module with the name/) { run_with }
    File.delete(path("TransitiveClosure.tla"))
    write("Other.tla", "---- MODULE Other ----\n---- MODULE TransitiveClosure ----\n====\n====\n")
    assert_no_answer(/Other\.tla has a module with the name/) { run_with }
    write("Other.tla", "---- MODULE Other ----\n---- MODULE Closure ----\n====\n====\n")
    assert_equal "ran\n", run_with.out
  end

  # TLC runs it in place of the spec's own definitions. With tlc2/overrides/TLCOverrides.class it doesn't even say so.
  def test_java_code_beside_the_spec_is_refused
    { "A.class" => "A.class", "B.CLASS" => "B.CLASS", "tlc2/overrides/TLCOverrides.class" => "tlc2" }.each do |file, named|
      write(file, "")
      assert_no_answer(%r{/#{named} can hold Java code}) { run_with }
      FileUtils.rm_r(path(named))
    end
    write("notes/A.class", "")
    write("A.jar", "")
    assert_equal "ran\n", run_with.out
  end

  # Those that the jar's manifest names.
  def test_another_jar_beside_tlc_is_refused
    write("tools/CommunityModules-deps.jar", "")
    assert_no_answer(/CommunityModules-deps\.jar is beside TLC/) { run_with }
  end

  # Only with the real jar, which `rake recorded` has.
  def test_every_module_and_class_in_the_jar_is_known
    inside = File.binread(TLA::Tools.jar)
    modules = inside.scan(%r{tla2sany/StandardModules/(\w+)\.tla}).flatten.uniq

    assert_equal TLA::Tools::SHA256, Digest::SHA256.hexdigest(inside)
    assert_equal modules.sort, TLA::Tools::STANDARD.sort
    assert_equal (inside.scan(%r{tlc2/module/(\w+)\.class}).flatten.uniq - modules).sort, TLA::Tools::CLASSES.sort
  end if RecordedJava::MODE != :replay

  def test_a_program_that_takes_too_long_is_no_answer
    tools = tools(java: pretend("exit 1"))

    assert_no_answer(/was stopped after 1 s,.*\nNext: give it fewer values to try in the \.cfg, or more time\.\z/) { stopped_at_once { tools.run("some.Program", write("A.tla", ""), timeout: 1) { [] } } }
  end

  # SANY reads no .cfg, so fewer values wouldn't help it: it is slow on a busy machine.
  def test_sany_that_takes_too_long_says_the_machine_may_be_busy
    tools = TLA::Tools.new(pretend("exit 1"))

    assert_no_answer(/\Atla2sany\.SANY was stopped after 1 s,.*\nNext: run this again when the machine is less busy\.\z/) do
      stopped_at_once { tools.run("tla2sany.SANY", write("A.tla", ""), timeout: 1) { [] } }
    end
  end

  # RFC 0031: no gem holds a program that RubyGems can't install.
  def test_the_gem_holds_no_jar_and_needs_the_core_at_its_own_version
    folder = File.expand_path("..", __dir__)
    gem = Gem::Specification.load("#{folder}/pinky-tla.gemspec")

    assert_includes gem.files, "LICENSE"
    assert_empty gem.files.grep(/\.jar\z/i)
    assert_equal ["MIT"], gem.licenses
    assert_equal Gem::Requirement.new("= #{Pinky::VERSION}"), gem.runtime_dependencies.find { |needed| needed.name == "pinky-core" }.requirement
    assert_equal File.read("#{folder}/../LICENSE"), File.read("#{folder}/LICENSE")
  end
end
