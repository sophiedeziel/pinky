# frozen_string_literal: true

require "fileutils"
require "tmpdir"
require "pinky-tla"
require_relative "recorded_java"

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

  # Each program that the block runs is stopped as if its time was up, having written `out` (Command::TookTooLong). So a test
  # of what Pinky makes of a stop waits for no real limit (#526). CommandTest stops a real program.
  def stopped_at_once(out = "")
    Thread.current[:stopped_at_once] = out
    yield
  ensure
    Thread.current[:stopped_at_once] = nil
  end

  # A module, since RecordedJava puts one before Command.run too.
  module StoppedAtOnce
    def run(...)
      out = Thread.current[:stopped_at_once] or return super
      raise TLA::Command::TookTooLong.new(out, 0.0)
    end
  end
  TLA::Command.singleton_class.prepend(StoppedAtOnce)

  # What a real Java answered, recorded (RecordedJava). `rake recorded` and RECORD=1 ask the Java of this machine: `as_it_is`
  # starts it as Pinky does, and otherwise it starts faster (QuickJava).
  def real_java(as_it_is: false) = RecordedJava.java(as_it_is:)

  # There is no answer, which says `words` and ends with one line on what to do next.
  def assert_no_answer(words, &)
    error = assert_raises(TLA::NoAnswer, &)
    assert_match(words, error.message)
    assert_match(/\nNext: .+\.\z/, error.message)
    assert_equal 1, error.message.scan("Next: ").size
    error.message
  end
end
