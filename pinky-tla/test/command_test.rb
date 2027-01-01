# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

class CommandTest < Minitest::Test
  include Programs

  def test_the_words_reach_the_program_as_they_are
    done = TLA::Command.run(program("say", 'printf "%s|" "$@"'), "a b", "$HOME; é", timeout: 30)

    assert_equal "a b|$HOME; é|", done.out
    assert_predicate done.status, :success?
  end

  def test_what_would_change_java_is_not_handed_on
    before = ENV.fetch("JAVA_TOOL_OPTIONS", nil)
    ENV["JAVA_TOOL_OPTIONS"] = "-Dtlc2.TLC.stopAfter=1"

    assert_equal "none", TLA::Command.run(program("say", 'printf "${JAVA_TOOL_OPTIONS-none}"'), "", timeout: 30).out
  ensure
    ENV["JAVA_TOOL_OPTIONS"] = before
  end

  def test_a_program_that_takes_too_long_is_stopped
    assert_raises(TLA::Command::TookTooLong) { TLA::Command.run(program("slow", "sleep 60"), "", timeout: 0.1) }
  end

  # What it wrote until then is kept, with the processor time it got: a busy machine gives it less than its time (#498).
  def test_what_a_stopped_program_wrote_is_kept
    stopped = assert_raises(TLA::Command::TookTooLong) { TLA::Command.run(program("slow", "echo begun\nwhile :; do :; done"), "", timeout: 1) }

    assert_equal "begun\n", stopped.out
    assert_operator stopped.processor, :>, 0.1
    assert_operator stopped.processor, :<, 30
  end

  # With what it started itself, which would otherwise go on. It is stopped only once both run, however long that takes.
  def test_nothing_is_left_running_when_it_is_stopped
    slow = program("slow", "sleep 600 &\necho $! > #{path("new").inspect}\nmv #{path("new").inspect} #{path("pid").inspect}\nwait")
    run = Thread.new { TLA::Command.run(slow, "", timeout: 600) }
    run.report_on_exception = false
    sleep 0.05 until File.exist?(path("pid")) || !run.alive?
    run.raise(TLA::Command::TookTooLong)

    assert_raises(TLA::Command::TookTooLong) { run.value }
    assert gone?(File.read(path("pid")).to_i)
  end

  # Once killed, it stays a moment until the system has taken note.
  def gone?(pid)
    600.times do
      Process.kill(0, pid)
      sleep 0.1
    end
    false
  rescue Errno::ESRCH
    true
  end
end
