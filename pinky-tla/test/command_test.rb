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

  # With what it started itself, which would otherwise go on.
  def test_nothing_is_left_running_when_the_time_is_up
    slow = program("slow", "sleep 60 &\necho $! > #{path("pid").inspect}\nwait")

    assert_raises(TLA::Command::TookTooLong) { TLA::Command.run(slow, "", timeout: 1) }
    # Once killed, it stays a moment until the system has taken note.
    gone = 50.times.any? do
      Process.kill(0, File.read(path("pid")).to_i)
      sleep 0.1
      false
    rescue Errno::ESRCH
      true
    end
    assert gone
  end
end
