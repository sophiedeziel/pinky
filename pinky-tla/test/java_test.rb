# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# Finding a Java that can run TLC (RFC 0016, "Java, for the checks only").
class JavaTest < Minitest::Test
  include Programs

  # What macOS says when /usr/bin/java is there, and no Java is.
  STUB = <<~SH
    echo "The operation couldn’t be completed. Unable to locate a Java Runtime." >&2
    echo "Please visit http://www.java.com for information on installing Java." >&2
    exit 1
  SH

  # Only `rake recorded` has a real one.
  def test_the_java_of_this_machine_is_found
    java = TLA::Java.find(env: ENV)

    assert_operator java.version, :>=, TLA::Java::OLDEST
    assert File.executable?(java.program), java.program
  end if RecordedJava::MODE == :compare

  def find(*folders, home: "", fetched: []) = TLA::Java.find(env: { "PATH" => folders.map { |f| path(f) }.join(":"), "JAVA_HOME" => home }, fetched:)

  def test_without_any_java_it_says_how_to_get_one
    message = assert_no_answer(/there is none here\.?\n/) { find("empty") }

    assert_includes message, "Next: run pnk spec --fetch-java, which fetches one for Pinky alone, or install Java 11 or later yourself"
    assert_match(%r{install Java 11 or later yourself, for example from https://adoptium\.net\.\z}, message)
    refute_includes message, "JAVA_HOME"
  end

  def test_the_java_on_the_path_is_found
    java = program("bin/java", Programs.version(21))

    assert_equal TLA::Java.new(program: java, version: 21), find("bin")
  end

  def test_the_stub_of_macos_is_not_a_java
    program("usr/java", STUB)

    assert_no_answer(%r{usr/java: it isn't a working Java \(The operation couldn’t be completed}) { find("usr") }
  end

  def test_a_java_behind_the_stub_is_found
    program("usr/java", STUB)
    java = program("bin/java", Programs.version(17))

    assert_equal java, find("usr", "bin").program
    assert_equal java, find("usr", fetched: [java]).program
  end

  def test_a_java_that_is_too_old_is_refused_and_11_is_not
    program("eight/java", Programs.version("1.8"))
    program("ten/java", Programs.version("10"))
    java = program("eleven/java", Programs.version("11"))

    assert_no_answer(/it is Java 8, which is too old\n.*it is Java 10, which is too old/) { find("eight", "ten") }
    assert_equal java, find("eight", "ten", "eleven").program
  end

  def test_java_home_comes_first
    program("bin/java", Programs.version(17))
    java = program("home/bin/java", Programs.version(21))

    assert_equal java, find("bin", home: path("home")).program
  end

  def test_a_java_home_without_a_java_that_works_is_named
    program("old/bin/java", Programs.version("1.8"))

    assert_no_answer(/^  JAVA_HOME is #{path("none")}, which has no bin\/java$/) { find("bin", home: path("none")) }
    assert_no_answer(/^  JAVA_HOME is jdk, which isn't a full path$/) { find("bin", home: "jdk") }
    assert_no_answer(/^  JAVA_HOME is #{path("old")}, whose bin\/java can't be used\n.*it is Java 8, which is too old$/) { find("bin", home: path("old")) }
  end

  def test_a_folder_of_the_path_that_is_not_a_full_path_is_left_out
    program("java", Programs.version(21))

    Dir.chdir(@folder) { assert_no_answer(/none here/) { TLA::Java.find(env: { "PATH" => ".:", "JAVA_HOME" => "." }, fetched: []) } }
  end

  def test_a_program_that_cannot_be_started_is_no_java
    file = write("bin/java", "\x00 not a program")
    File.chmod(0o755, file)

    assert_no_answer(%r{bin/java: it }) { find("bin") }
  end
end
