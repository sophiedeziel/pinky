# frozen_string_literal: true

require "minitest"

# Loaded before each test file (Tests#run_file). When a file calls `exit 0` as it loads, Minitest runs the tests that were
# defined so far, and the rest are dropped without a word. Ruby still has that exit in `$!` when Minitest starts.
module WholeFile
  def run(...)
    return super unless $!

    warn "The test file ended before its last line, or an at_exit of its own called exit (#{$!.class}). None of its tests were run."
    false
  end
end

Minitest.singleton_class.prepend(WholeFile)
