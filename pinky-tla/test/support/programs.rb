# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "pinky-tla"
require_relative "quick_java"

# A folder of its own for each test, whose name has a space and an accent, and programs that take the place of Java.
module Programs
  TLA = Pinky::Internal::TLA

  # What a Java says of itself.
  def self.version(version) = "echo '    java.specification.version = #{version}' >&2"

  def setup = @folder = File.realpath(Dir.mktmpdir("pinky tlà"))
  def teardown = FileUtils.remove_entry(@folder)

  def path(name) = File.join(@folder, name)

  def write(name, text)
    FileUtils.mkdir_p(File.dirname(path(name)))
    File.write(path(name), text)
    path(name)
  end

  # A program that runs `script`, in place of Java.
  def program(name, script) = write(name, "#!/bin/sh\n#{script}\n").tap { |file| File.chmod(0o755, file) }

  # A Java that runs `script`, whatever it is asked.
  def pretend(script) = TLA::Java.new(program: program("pretend", script), version: 21)

  # The Java of this machine. Set JAVA_HOME to run these tests with one that isn't on the PATH. `as_it_is` starts it as Pinky
  # does, and otherwise it starts faster (QuickJava).
  def real_java(as_it_is: false)
    as_it_is ? TLA::Java.find : QuickJava.find
  rescue TLA::NoAnswer
    skip "it needs a real Java, #{TLA::Java::OLDEST} or later: set JAVA_HOME to one"
  end

  # There is no answer, which says `words` and ends with one line on what to do next.
  def assert_no_answer(words, &)
    error = assert_raises(TLA::NoAnswer, &)
    assert_match(words, error.message)
    assert_match(/\nNext: .+\.\z/, error.message)
    assert_equal 1, error.message.scan("Next: ").size
    error.message
  end
end
