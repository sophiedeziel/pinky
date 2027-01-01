# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"

# The clock of the search and the proof's replays (#475, #492). Each case runs in its own process, since a stop ends it.
class CallClockTest < Minitest::Test
  LIB = File.expand_path("../lib", __dir__)
  SETUP = 'require "pinky"; require "pinky/internal/call_clock"; require "pinky/internal/prover/time_limit"; '

  # A call that ended is off the clock, however long the check then goes on without one. Its twin is still running at
  # its deadline, and ends the check.
  def test_only_a_call_that_is_still_running_is_stopped
    ended = Thread.new { clocked("clock.timed([]) { nil }; sleep 12; puts :ended") }
    running = Thread.new { clocked("clock.timed([]) { sleep 12 }; puts :ended") }

    out, status = ended.value
    assert_equal [0, "ended\n"], [status.exitstatus, out]
    out, status = running.value
    assert_equal 2, status.exitstatus, out
    assert_match(/^No answer: the app's code at .* ran for more than 10 seconds here, in this run: the empty system\. A very busy machine/, out)
  end

  private

  def clocked(code)
    Open3.capture2e(RbConfig.ruby, "-I#{LIB}", "-e", "#{SETUP}Pinky::Internal::CallClock.open('here') { |clock| #{code} }")
  end
end
