# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# The Java that the tests start faster, when its first small run fails.
class QuickJavaTest < Minitest::Test
  include Programs

  def test_a_first_run_that_fails_is_said_in_one_line_and_java_is_started_without_its_classes
    java = nil
    _, err = capture_io { java = QuickJava.quick(pretend("echo broken >&2; exit 3")) }

    assert_match(/\Awarning: QuickJava: TLC didn't keep its classes \(.*exit code 3.*broken\), so the tests start Java the slow way\.\n\z/, err)
    refute_match(/SharedArchiveFile/, File.read(java.program))
  end
end
