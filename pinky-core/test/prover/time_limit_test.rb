# frozen_string_literal: true

require "open3"
require "minitest/autorun"
require "timeout"
require "pinky"
require "pinky/internal/proof"

# A call with a time limit runs in a child process of its own (#398), and Ctrl-C stops a walk in this one (#312, #220).
class TimeLimitTest < Minitest::Test
  include Pinky::Internal::Prover

  SECONDS = 0.05
  LIB = File.expand_path("../../lib", __dir__)

  def limit(seconds = SECONDS) = TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds)
  def hooks_on = ObjectSpace.each_object(TracePoint).count(&:enabled?)

  # Every child was reaped: none runs, and none is a zombie.
  def assert_no_child
    assert_raises(Errno::ECHILD) { Process.wait(-1, Process::WNOHANG) }
  end

  # What a Ruby of its own wrote and how it ended, with nil for one that was still running after `longest` seconds, and was
  # killed: a time limit that never ends the code must fail a test, and not hang the tests.
  def ruby(code, longest: 60)
    Open3.popen3(RbConfig.ruby, "-W0", "-I", LIB, "-I", File.expand_path("..", __dir__), "-e", code, pgroup: true) do |input, out, err, running|
      input.close
      said = [Thread.new { out.read }, Thread.new { err.read }]
      ended = running.join(longest)
      Process.kill(:KILL, -running.pid) unless ended
      [*said.map(&:value), (running.value if ended)]
    end
  end

  def test_an_answer_in_time_is_given_and_leaves_no_hook_on
    assert_equal [:some], limit(600).run { Exploration.paths(:a) { :some } }.map { |path| path.outcome.value }
    assert_equal 0, hooks_on
    assert_no_child
  end

  # The heart of #398: the parent never runs the code, so nothing that it changes in memory reaches what comes after.
  def test_what_the_code_changes_stays_in_its_child
    $changed = false
    kept = {}

    assert_equal :done, limit(600).run { ($changed = true) && (kept[:off] = true) && :done }
    refute $changed
    assert_empty kept
  ensure
    $changed = nil
  end

  # In a Ruby of its own: a limit that didn't end the code would hang the tests, or end them. The one test of a real limit,
  # on the computer's own clock (#526): what ends the child is a SIGKILL at a real deadline, and a moved clock would only
  # show that the parent reads its time. The limit is 0.2 seconds, so the seven kinds take about 1.4 s.
  def test_code_that_doesnt_end_in_time_gives_no_answer_and_leaves_no_child
    kinds = {
      "a loop" => "nil while true",
      "a sleep" => "sleep",
      "a loop that rescues every error" => "loop { begin; nil while true; rescue Exception; nil; end }",
      "the stop held back" => "Thread.handle_interrupt(Object => :never) { nil while true }",
      "a long cleanup" => "begin; nil while true; ensure; sleep 30; end",
      "a walk" => "Exploration.paths(:a) { nil while true }",
      "a walk that raises and rescues" => "Exploration.paths(:a) { loop { raise ArgumentError rescue nil } }"
    }
    out, err, status = ruby(<<~RUBY)
      require "pinky/internal/proof"
      include Pinky::Internal::Prover
      { #{kinds.map { |kind, code| "#{kind.inspect} => -> { #{code} }" }.join(", ")} }.each do |kind, code|
        from = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        answer = TimeLimit.new(from + 0.2).run(&code)
        took = Process.clock_gettime(Process::CLOCK_MONOTONIC) - from
        child = begin; Process.wait(-1, Process::WNOHANG); "a child"; rescue Errno::ECHILD; "no child"; end
        puts "\#{kind}: \#{answer.inspect}, \#{took < 5 ? "in time" : "late"}, \#{child}, \#{ObjectSpace.each_object(TracePoint).count(&:enabled?)} hooks"
      end
    RUBY

    assert status&.success?, err
    assert_equal kinds.keys.map { |kind| "#{kind}: nil, in time, no child, 0 hooks" }, out.lines(chomp: true)
  end

  def test_an_error_of_the_code_is_raised_here
    error = assert_raises(ArgumentError) { limit(600).run { raise ArgumentError, "no" } }
    assert_equal "no", error.message
    # One that Marshal can't write is told by its class and message.
    unwritable = Class.new(StandardError)
    error = assert_raises(RuntimeError) { limit(600).run { raise unwritable, "odd" } }
    assert_match(/: odd\z/, error.message)
  end

  # A `return`, `break` or `throw` ends the child there: the parent's own code after it must not run in the child.
  def test_a_jump_out_of_the_block_gives_no_answer
    assert_nil(catch(:out) { limit(600).run { throw :out, :jumped } })
    assert_equal :after, jumped_out
    assert_no_child
  end

  def jumped_out
    limit(600).run { return :jumped }
    :after
  end

  # A child has a Z3 of its own: one that wrote to the parent's would mix up its answers.
  def test_a_child_asks_a_z3_of_its_own
    Solver.open do |solver|
      ours = solver.send(:z3).pid

      refute_equal ours, limit(600).run { solver.send(:z3).pid }
      assert_equal ours, solver.send(:z3).pid
    end
  end

  # The app's code writes on the same output as the child, so the answer comes on a pipe of Pinky's own.
  def test_what_the_code_writes_on_its_output_is_no_answer
    out, err, status = ruby(<<~RUBY)
      require "pinky/internal/proof"
      p Pinky::Internal::Prover::TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + 600).run {
        $stdout.write(Marshal.dump([:returned, :fake])); $stdout.flush; :real
      }
    RUBY

    assert status&.success?, err
    assert out.b.end_with?("fake:real\n"), out.inspect
  end

  # Proof::Ending refuses `fork` to the app's code, also in the child, and lets Pinky's own through (#319).
  def test_the_apps_fork_is_still_refused_in_the_child
    answer = Pinky::Internal::Proof::Ending.refused do
      limit(600).run do
        fork
        :forked
      rescue SystemExit => e
        e.message
      end
    end

    assert_equal "fork", answer
    assert_no_child
  end

  # The child of a parent that was ended with SIGKILL, which no `ensure` hears, ends too: no orphan runs on.
  def test_the_child_ends_when_its_parent_is_killed
    out, err, status = ruby(<<~RUBY)
      require "pinky/internal/proof"
      reader, writer = IO.pipe
      parent = fork do
        reader.close
        Pinky::Internal::Prover::TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + 600).run do
          writer.puts(Process.pid)
          writer.close
          nil while true
        end
      end
      writer.close
      child = Integer(reader.gets)
      Process.kill(:KILL, parent)
      Process.wait(parent)
      gone = 100.times.any? do
        sleep 0.05
        Process.kill(0, child)
        false
      rescue Errno::ESRCH
        true
      end
      puts gone ? "gone" : "still running"
      Process.kill(:KILL, child) unless gone
    RUBY

    assert status&.success?, err
    assert_equal "gone\n", out
  end

  # Ctrl-C reaches pnk, which waits for the child: the child is ended and reaped, and the stop goes on to pnk.
  def test_ctrl_c_ends_and_reaps_the_child
    out, err, status = ruby(<<~RUBY)
      require "pinky/internal/proof"
      limit = Pinky::Internal::Prover::TimeLimit
      trap("INT") { limit.interrupt }
      started, running = IO.pipe
      Thread.new { started.gets; Process.kill(:INT, Process.pid) }
      begin
        limit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + 600).run { running.puts(:running); nil while true }
        puts "went on"
      rescue Interrupt => e
        puts e.message
      end
      puts(begin; Process.wait(-1, Process::WNOHANG); "a child is left"; rescue Errno::ECHILD; "no child is left"; end)
      puts limit.interrupted?
    RUBY

    assert status&.success?, err
    assert_equal "interrupted\nno child is left\ntrue\n", out
  end

  # Without fork, as on Windows and JRuby, the check ends at once with no answer, and names the code (decision 2a of #398).
  def test_without_fork_the_check_ends_with_no_answer_when_the_time_runs_out
    out, err, status = ruby(<<~RUBY)
      Process.singleton_class.send(:undef_method, :fork)
      require "pinky/internal/proof"
      require "support/moved_clock"
      limit = Pinky::Internal::Prover::TimeLimit
      $changed = false
      MovedClock.use do |time|
        p limit.new(time.now + 600).run { ($changed = true) && :quick }
        $stdout.flush
        Pinky::Internal::Proof::Ending.refused do
          limit.new(time.now + 0.2).run { time.move(1); nil while true }
        end
      end
      puts "went on"
    RUBY

    assert_equal 2, status&.exitstatus, err
    assert_equal ":quick\n", out
    assert_match(/\ANo answer: the app's code at -e:\d+:in .* ran out of time, and this Ruby has no fork.*\nNext: /m, err)
  end

  # A busy machine may let the time run out before the timer starts: it still ends the check, and doesn't wait for ever.
  # Here the clock moves past the deadline between the look in `run` and the timer.
  def test_without_fork_a_time_that_ran_out_before_the_timer_started_still_ends_the_check
    _, err, status = ruby(<<~RUBY)
      Process.singleton_class.send(:undef_method, :fork)
      require "pinky/internal/proof"
      require "support/moved_clock"
      limit = Pinky::Internal::Prover::TimeLimit
      MovedClock.use do |time|
        limit.prepend(Module.new { private define_method(:here) { |&code| time.move(0.05) && super(&code) } })
        limit.new(time.now + 0.01).run { nil while true }
      end
    RUBY

    assert_equal 2, status&.exitstatus, err
  end

  # Ctrl-C stops a walk in this process from another thread, as `interrupt` does, once its code is reached. What the code says
  # after that, or :stopped.
  def interrupted(&code)
    reached = false
    stopper = Thread.new do
      Thread.pass until reached
      TimeLimit.listening.__send__(:stop)
    end
    Exploration.paths(:a) do |a|
      reached = true
      code.call(a)
    end
    :went_on
  rescue Interrupt
    :stopped
  ensure
    stopper&.join
  end

  def test_no_hook_is_on_after_ctrl_c_stopped_a_walk
    { "a loop" => ->(_) { nil while true },
      "a sleep" => ->(_) { sleep },
      "errors" => ->(_) { loop { Integer("x") rescue nil } },
      "calls to C" => ->(_) { loop { [2, 1].sort } } }.each do |kind, code|
      assert_equal :stopped, interrupted(&code), kind
      assert_equal 0, hooks_on, kind
    end
  end

  # Else the code could go into another one between the last look and the stop.
  def test_every_hook_is_off_when_the_stop_looks_whether_the_code_is_in_one
    on = []
    looked = Watch.method(:hearing?)
    count = -> { on << hooks_on }
    Watch.define_singleton_method(:hearing?) { |thread| count.call && looked.call(thread) }
    interrupted { nil while true }

    assert_equal [0], on.uniq
  ensure
    Watch.define_singleton_method(:hearing?, looked)
  end

  # Once the person stopped the check, no walk starts.
  def test_no_walk_starts_once_the_check_was_interrupted
    TimeLimit.instance_variable_set(:@interrupted, true)
    walked = false

    assert_raises(Interrupt) { TimeLimit.hearing([]) { walked = true } }
    refute walked
  ensure
    TimeLimit.instance_variable_set(:@interrupted, false)
  end

  # The app's own handler of a signal, which can take no lock.
  def test_a_signal_handler_can_still_end_the_program
    _, err, status = ruby(<<~RUBY)
      require "pinky/internal/proof"
      trap("USR1") { exit!(7) }
      Process.kill(:USR1, Process.pid)
      sleep
    RUBY

    assert_equal 7, status&.exitstatus, err
  end

  def test_a_thread_error_of_the_block_doesnt_run_it_again
    runs = 0

    assert_raises(ThreadError) { TimeLimit.with_hooks_on { (runs += 1) && raise(ThreadError) } }
    assert_equal 1, runs
  end
end
