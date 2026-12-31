# frozen_string_literal: true

require "open3"
require "minitest/autorun"
require "timeout"
require "pinky"
require "pinky/internal/proof"

# Stopping a walk when its time is out (#220). The code of each test goes on until it is stopped, so none depends on how
# fast the machine is. LevelsInTimeTest has the crash itself.
class TimeLimitTest < Minitest::Test
  include Pinky::Internal::Prover

  SECONDS = 0.05

  # Until the code is reached: on a busy machine the time may run out before the walk starts.
  def stopped(&code)
    reached = false
    answer = :none
    Timeout.timeout(60) do
      until reached
        limit = TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + SECONDS)
        answer = limit.run do
          Exploration.paths(:a) do |a|
            reached = true
            code.call(a)
          end
        end
      end
    end
    answer
  end

  # Watch stops code that waits after this time, instead of its own 5 seconds.
  def with_longest_wait(seconds)
    usual = Watch.send(:remove_const, :LONGEST_WAIT)
    Watch.const_set(:LONGEST_WAIT, seconds)
    yield
  ensure
    Watch.send(:remove_const, :LONGEST_WAIT)
    Watch.const_set(:LONGEST_WAIT, usual)
  end

  # Waits, as code does for a thread that ended. Only so long, since Timeout can't stop a walk.
  def wait_for_nothing
    from = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    Thread.pass while Process.clock_gettime(Process::CLOCK_MONOTONIC) - from < 30
    @waited_out = true
  end

  def hooks_on = ObjectSpace.each_object(TracePoint).count(&:enabled?)

  # A stand-in for the app's code that rescues what stops it.
  def rescuing
    loop { nil }
  rescue Interrupt
    yield
  end

  def test_no_hook_is_on_after_the_time_ran_out
    { "a loop" => ->(_) { nil while true },
      "a sleep" => ->(_) { sleep },
      "errors" => ->(_) { loop { Integer("x") rescue nil } },
      "calls to C" => ->(_) { loop { [2, 1].sort } } }.each do |kind, code|
      assert_nil stopped(&code), kind
      assert_equal 0, hooks_on, kind
    end
  end

  def test_an_answer_in_time_is_given_and_leaves_no_hook_on
    limit = TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + 600)

    assert_equal [:some], limit.run { Exploration.paths(:a) { :some } }.map { |path| path.outcome.value }
    assert_equal 0, hooks_on
    assert_nil TimeLimit.here
  end

  def test_what_the_code_answers_after_it_rescued_the_stop_is_dropped
    rescued = false

    # Again when the stop came before the code could rescue it.
    assert_nil(stopped { rescuing { rescued = true } }) until rescued
  end

  # The hooks are on again by then: only Watch stops code that waits.
  def test_code_that_rescues_the_stop_and_then_waits_is_stopped
    rescued = false

    with_longest_wait(0.2) { assert_nil(stopped { rescuing { (rescued = true) && wait_for_nothing } }) until rescued }
    refute @waited_out
    assert_equal 0, hooks_on
  end

  # While the hooks are off, nothing would keep the check from ending here, or from going on twice. So these wait until they are
  # on, and Watch stops the walk.
  def test_nothing_ends_or_doubles_the_check_while_the_hooks_are_off
    ends = { "exit!" => "exit!(0)", "Process.exit!" => "Process.exit!(0)", "exec" => "exec('true')", "fork" => "fork",
             "Process.fork" => "Process.fork", "_fork" => "Process._fork", "popen" => "IO.popen('-')",
             "exit! in a fiber with its own storage" => "Fiber.new(storage: {}) { exit!(0) }.resume",
             "fork in a fiber with its own storage" => "Fiber.new(storage: {}) { fork }.resume" }
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", <<~RUBY)
      require "pinky/internal/proof"
      include Pinky::Internal::Prover
      # The code holds the stop back, so it runs on while the hooks are off. They stay off until it waits for them.
      TimeLimit.prepend(Module.new do
        private

        def wait = super { yield && $done || ($trying && @code.stop?) }
      end)
      { #{ends.map { |name, code| "#{name.inspect} => -> { #{code} }" }.join(", ")} }.each do |name, code|
        said = nil
        until said
          $trying = $done = false
          TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + #{SECONDS}).run do
            Exploration.paths(:a) do
              limit = TimeLimit.here
              Thread.handle_interrupt(Interrupt => :never) do
                nil until limit.instance_variable_get(:@late) && limit.instance_variable_get(:@hooks).none?(&:enabled?)
                $trying = true
                code.call
                said = "went on"
              rescue Exception => e
                said = e.class.name
              ensure
                $done = true
              end
            end
          end
          $done = true
        end
        puts "\#{name}: \#{said}"
      end
    RUBY

    assert status.success?, err
    assert_equal ends.keys.map { |name| "#{name}: #{Walk::Stopped}" }, out.lines(chomp: true)
  end

  # The stop waits for the hooks as it arrives, so Watch sees the first thing that the code does then, whatever it is.
  def test_the_hooks_are_on_again_before_the_code_can_do_anything_after_the_stop
    ended = Thread.new { nil }.tap(&:join)
    { "exit!" => -> { exit!(0) }, "fork" => -> { fork }, "a new thread" => -> { Thread.new { sleep } },
      "Queue#pop" => -> { Queue.new.pop }, "join" => -> { ended.join } }.each do |kind, code|
      after = nil
      until after
        stopped do
          nil while true
        ensure
          begin
            code.call
            after = "went on"
          rescue Walk::Stopped => e
            after = e.class
          end
        end
      end

      assert_equal Walk::Stopped, after, kind
      assert_equal 0, hooks_on, kind
    end
  end

  # The app's own handler of a signal, which can take no lock.
  def test_a_signal_handler_can_still_end_the_program
    _, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", <<~RUBY)
      require "pinky/internal/proof"
      trap("USR1") { exit!(7) }
      Pinky::Internal::Prover::TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + 600).run do
        Process.kill(:USR1, Process.pid)
        sleep
      end
    RUBY

    assert_equal 7, status.exitstatus, err
  end

  # The timer doesn't know of hooks that are still going on, and leaves them on.
  def test_no_walk_starts_when_the_time_ran_out_while_its_hooks_went_on
    walked = false
    limit = TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + SECONDS)
    late = -> { limit.instance_variable_get(:@late) }

    assert_nil(limit.run do
      TimeLimit.held do
        sleep 0.001 until late.call
        TimeLimit.hearing([]) { walked = true }
      end
    end)
    refute walked
  end

  # Else the code could go into another one between the timer's last look and the stop.
  def test_every_hook_is_off_when_the_timer_looks_whether_the_code_is_in_one
    on = []
    looked = Watch.method(:hearing?)
    count = -> { on << hooks_on }
    Watch.define_singleton_method(:hearing?) { |thread| count.call && looked.call(thread) }
    stopped { nil while true }

    assert_equal [0], on.uniq
  ensure
    Watch.define_singleton_method(:hearing?, looked)
  end

  # The hooks on one method count too: inside an error's own `backtrace`, which Ruby asks for as it raises, a stop that lands
  # in one ends Ruby as well.
  def test_no_stop_lands_in_a_hook_on_one_method
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", <<~RUBY)
      require "pinky/internal/proof"
      include Pinky::Internal::Prover
      $looks = 0
      $reached = false
      $landed = "no stop landed in the hook"
      Watch.singleton_class.prepend(Module.new { def hearing?(...) = super.tap { $looks += 1 } })
      # Holds the code in the hook until the timer has looked for it twice.
      Watch::OneMethod.prepend(Module.new do
        def method_id
          sleep 0.001 until $looks >= 2 if $reached
          super
        rescue Interrupt
          $landed = "a stop landed in the hook"
          raise
        end
      end)
      Watch.prepend(Module.new { private def called(event, *) = (event.method_id if event.is_a?(Watch::OneMethod)) })
      mine = Class.new(StandardError) { define_method(:backtrace) { ($reached = true) && Queue.new([1]).pop && super() } }
      until $reached
        TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + #{SECONDS}).run do
          Exploration.paths(:a) { loop { raise mine rescue nil } }
        end
      end
      puts $landed
    RUBY

    assert status.success?, err
    assert_equal "no stop landed in the hook\n", out
  end

  def limit(seconds = SECONDS) = TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds)

  def test_a_stop_after_a_walk_has_ended_leaves_its_hooks_off
    walked = false
    until walked
      limit.run do
        Exploration.paths(:a) { true }
        walked = true
        nil while true
      end
    end

    assert_equal 0, hooks_on
  end

  def test_no_stop_arrives_while_the_hooks_of_a_walk_go_on
    held = false
    one = limit
    slow = Module.new do
      define_method(:with) do |hooks, &walks|
        super(hooks) do
          sleep 0.001 until Thread.current.pending_interrupt?
          held = true
          walks.call
        end
      end
    end
    Watch.prepend(slow)

    assert_nil(one.run { Exploration.paths(:a) { true } })
    assert held
  ensure
    slow.remove_method(:with)
  end

  # Nobody can see from outside what holds the stop back: a fiber has only its own frames, and one that yielded leaves none.
  def test_the_hooks_go_on_when_the_code_holds_the_stop_back
    never = ->(&code) { Thread.handle_interrupt(Interrupt => :never, &code) }
    { "no fiber" => ->(code) { never.call { code.call } },
      "a fiber" => ->(code) { never.call { Fiber.new(&code).resume } },
      "an enumerator" => ->(code) { never.call { Enumerator.new { |all| all << code.call }.next } },
      "a fiber that yielded" => ->(code) { Fiber.new { never.call { Fiber.yield } }.resume && nil || code.call },
      "a fiber in a fiber, that yielded" => ->(code) { Fiber.new { Fiber.new { never.call { Fiber.yield } }.resume }.resume && nil || code.call },
      "an enumerator that yielded" => ->(code) { Enumerator.new { |all| never.call { all << 1 } }.next && code.call } }.each do |kind, inside|
      on = nil
      while on.nil?
        stopped do
          hooks = TimeLimit.here.instance_variable_get(:@hooks)
          inside.call(lambda do
            nil until Thread.pending_interrupt?
            from = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            nil until (on = hooks.all?(&:enabled?)) || Process.clock_gettime(Process::CLOCK_MONOTONIC) - from > 20
          end)
        end
      end

      assert on, kind
      assert_equal 0, hooks_on, kind
    end
  end

  # The time between two stops, instead of a second.
  def with_stops_every(seconds)
    usual = TimeLimit.send(:remove_const, :AGAIN)
    TimeLimit.const_set(:AGAIN, seconds)
    yield
  ensure
    TimeLimit.send(:remove_const, :AGAIN)
    TimeLimit.const_set(:AGAIN, usual)
  end

  # Long enough for a cleanup of a few seconds, which a second stop would cut short.
  def test_the_second_stop_comes_10_seconds_after_the_first
    assert_in_delta 10.0, TimeLimit.const_get(:AGAIN)
  end

  def test_code_that_goes_on_after_a_stop_is_stopped_again
    rescued = 0
    with_stops_every(0.05) do
      assert_nil(stopped { rescuing { (rescued += 1) && rescuing { (rescued += 1) && loop { nil } } } }) until rescued >= 2
    end

    assert_equal 0, hooks_on
  end

  # Else they would all arrive, one after the other, in the cleanup of the code.
  def test_no_second_stop_is_sent_while_the_first_has_not_arrived
    sent = 0
    held = false
    with_stops_every(0.01) do
      until held
        sent = 0
        one = limit
        one.define_singleton_method(:stop) { (sent += 1) && super() }
        one.run do
          Thread.handle_interrupt(Interrupt => :never) do
            sleep 0.001 until Thread.pending_interrupt?
            sleep 0.3
            held = true
          end
        end
      end
    end

    assert_equal 1, sent
  end

  # A timer that is still at work could stop what comes after, or turn hooks on there.
  def test_the_timer_has_ended_when_the_limit_has
    ended = false
    one = limit
    one.define_singleton_method(:stop) do
      super()
      sleep # Until it is ended.
    ensure
      sleep 0.3
      ended = true
    end
    one.run { sleep }

    assert ended
  end

  def test_a_limit_inside_another_leaves_the_outer_one_known
    outer = limit(600)

    assert_same(outer, outer.run { limit(600).run { nil } || TimeLimit.here })
  end

  def test_a_thread_error_of_the_block_doesnt_run_it_again
    runs = 0

    assert_raises(ThreadError) { TimeLimit.with_hooks_on { (runs += 1) && raise(ThreadError) } }
    assert_equal 1, runs
  end

  # The code holds the stop back itself, so it never arrives in there. The timer must not wait for it for ever: the hooks go
  # on again, and Watch stops the code where it waits.
  def test_code_that_holds_the_stop_back_is_still_stopped_where_it_waits
    with_longest_wait(0.2) { assert_nil(stopped { Thread.handle_interrupt(Interrupt => :never) { wait_for_nothing } }) }
    refute @waited_out
    assert_equal 0, hooks_on
    refute(Thread.list.any? { |thread| thread != Thread.current && thread.backtrace.to_a.any? { |line| line.include?("time_limit.rb") } })
  end
end
