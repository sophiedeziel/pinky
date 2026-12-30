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

  # While the hooks are off, nothing else would keep the check from ending here, or from going on twice.
  def test_nothing_ends_or_doubles_the_check_while_the_hooks_are_off
    ends = { "exit!" => "exit!(0)", "Process.exit!" => "Process.exit!(0)", "exec" => "exec('true')", "fork" => "fork",
             "Process.fork" => "Process.fork", "_fork" => "Process._fork", "popen" => "IO.popen('-')",
             "a thread" => "raise Thread.new { begin; exit!(0); rescue SystemExit => e; e; end }.value" }
    refused = { "Process.exit!" => "exit!", "Process.fork" => "fork", "_fork" => "fork", "popen" => "fork", "a thread" => "exit!" }
    # Fibers that don't inherit the storage of the walk's, and threads that no limit is known to.
    { "exit!" => "exit!(0)", "exec" => "exec('true')", "fork" => "fork" }.each do |name, code|
      ends["#{name} in a fiber with its own storage"] = "Fiber.new(storage: {}) { #{code} }.resume"
      ends["#{name} in a fiber made before"] = "made_before.resume(-> { #{code} })"
      ends["#{name} in a thread from such a fiber"] = "raise Fiber.new(storage: {}) { Thread.new { begin; #{code}; rescue SystemExit => e; e; end }.value }.resume"
      ends["#{name} in a thread that ran before"] = "asked << -> { #{code} }; raise answered.pop"
      ["a fiber with its own storage", "a fiber made before", "a thread from such a fiber", "a thread that ran before"].each do |where|
        refused["#{name} in #{where}"] = name
      end
    end
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", <<~RUBY)
      require "pinky/internal/proof"
      include Pinky::Internal::Prover
      # The code holds the stop back, so it runs on while the hooks are off. They stay off until it has tried: the second wait
      # of a stop comes before they go on again.
      TimeLimit.prepend(Module.new do
        private

        def stop = (@waits = 0) && super
        def wait = (@waits += 1) == 2 ? super { yield && $tried } : super
      end)
      made_before = nil
      asked = Queue.new
      answered = Queue.new
      Thread.new { loop { begin; asked.pop.call; answered << "went on"; rescue SystemExit => e; answered << e; end } }
      #{ends.map { |name, code| "tries = (tries || {}).merge(#{name.inspect} => -> { #{code} })" }.join("\n")}
      tries.each do |name, code|
        said = nil
        until said
          $tried = false
          made_before = Fiber.new { |code| code.call }
          TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + #{SECONDS}).run do
            Exploration.paths(:a) do
              limit = TimeLimit.here
              Thread.handle_interrupt(Interrupt => :never) do
                sleep 0.001 until limit.instance_variable_get(:@deaf)
                code.call
                said = "went on"
              rescue SystemExit => e
                said = e.message
              rescue Exception => e
                said = e.class.name
              ensure
                $tried = true
              end
            end
          end
        end
        puts "\#{name}: \#{said}"
      end
    RUBY

    assert status.success?, err
    assert_equal ends.keys.map { |name| "#{name}: #{refused.fetch(name, name)}" }, out.lines(chomp: true)
  end

  # The stop turns the hooks on as it arrives, so Watch sees the first thing that the code does then, whatever it is.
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

  # `pnk check` runs all of this in a handle_interrupt of its own. That holds no stop back, so the hooks must stay off while
  # Ruby does: here, while it asks an error for its backtrace inside `raise`.
  def test_a_handle_interrupt_around_the_check_doesnt_turn_the_hooks_on_before_the_stop_arrives
    answers = []
    late = Module.new { define_method(:held_back?) { super().tap { |answer| answers << answer } } }
    slow = Class.new(StandardError) { define_method(:backtrace) { (sleep 0.001 while answers.empty?) || super() } }
    limit = TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + 1)
    limit.singleton_class.prepend(late)

    assert_nil(Thread.handle_interrupt(SystemExit => :never) { limit.run { Exploration.paths(:a) { raise slow } } })
    refute_includes answers, true
    refute_empty answers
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

  # The timer sleeps once, until the time is out, and not again before it turns the hooks on.
  # Also in a fiber, where the timer can't see the handle_interrupt around it: a pause would leave time to start a wait.
  def test_the_hooks_go_on_at_once_when_the_code_holds_the_stop_back
    { "no fiber" => ->(code) { code.call }, "a fiber" => ->(code) { Fiber.new(&code).resume },
      "a fiber in a fiber" => ->(code) { Fiber.new { Fiber.new(&code).resume }.resume },
      "an enumerator" => ->(code) { Enumerator.new { |all| all << code.call }.next } }.each do |kind, inside|
      holds = false
      slept = []
      until holds
        slept.clear
        one = limit
        one.define_singleton_method(:sleep) { |seconds| (slept << seconds) && super(seconds) }
        one.run do
          Thread.handle_interrupt(Interrupt => :never) do
            inside.call(lambda do
              holds = true
              Kernel.sleep 0.001 until one.instance_variable_get(:@late) && !one.instance_variable_get(:@deaf)
            end)
          end
        end
      end

      assert_equal 1, slept.size, kind
    end
  end

  # A timer that is still at work could stop what comes after, or turn hooks on there.
  def test_the_timer_has_ended_when_the_limit_has
    ended = false
    one = limit
    one.define_singleton_method(:stop) do
      super()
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

    assert_raises(ThreadError) { TimeLimit.unless_deaf("fork") { (runs += 1) && raise(ThreadError) } }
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
