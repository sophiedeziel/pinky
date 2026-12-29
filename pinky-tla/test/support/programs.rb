# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "pinky-tla"

# A folder of its own for each test, whose name has a space and an accent, and programs that take the place of Java.
module Programs
  TLA = Pinky::Internal::TLA

  # Minitest gives only the number of tests that were skipped, and a run without Java shouldn't look like a whole one.
  NOT_RUN = []
  Minitest.after_run { warn "\nNOT RUN, for want of a real Java #{TLA::Java::OLDEST} or later (set JAVA_HOME to one):\n  #{NOT_RUN.sort.join("\n  ")}" if NOT_RUN.any? }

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

  # The Java of this machine. Set JAVA_HOME to run these tests with one that isn't on the PATH.
  def real_java
    TLA::Java.find
  rescue TLA::NoAnswer
    NOT_RUN << "#{self.class}##{name}"
    skip "it needs a real Java"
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
