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

    assert_nil(stopped { rescuing { rescued = true } })
    assert rescued
  end

  # The hooks are on again by then: only Watch stops code that waits.
  def test_code_that_rescues_the_stop_and_then_waits_is_stopped
    ended = Thread.new { nil }.tap(&:join)
    rescued = false

    with_longest_wait(0.2) { assert_nil(stopped { rescuing { (rescued = true) && (Thread.pass while ended) } }) }
    assert rescued
    assert_equal 0, hooks_on
  end

  # While the hooks are off, nothing else would keep the check from ending here, or from going on twice.
  def test_nothing_ends_or_doubles_the_check_while_the_hooks_are_off
    ends = { "exit!" => "exit!(0)", "Process.exit!" => "Process.exit!(0)", "exec" => "exec('true')", "fork" => "fork",
             "Process.fork" => "Process.fork", "_fork" => "Process._fork", "popen" => "IO.popen('-')",
             "a thread" => "raise Thread.new { begin; exit!(0); rescue SystemExit => e; e; end }.value" }
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", <<~RUBY)
      require "pinky/internal/proof"
      include Pinky::Internal::Prover
      # Keeps the hooks off until the code has tried: the second wait of a stop comes before they go on again.
      TimeLimit.prepend(Module.new do
        private

        def stop = (@waits = 0) && super
        def wait = (@waits += 1) == 2 ? super { |pause| yield(pause) && $tried } : super
      end)
      #{ends.map { |name, code| "tries = (tries || {}).merge(#{name.inspect} => -> { #{code} })" }.join("\n")}
      tries.each do |name, code|
        said = nil
        until said
          $tried = false
          TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + #{SECONDS}).run do
            Exploration.paths(:a) do
              nil while true
            rescue Interrupt
              begin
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
    refused = { "Process.exit!" => "exit!", "Process.fork" => "fork", "_fork" => "fork", "popen" => "fork", "a thread" => "exit!" }
    assert_equal ends.keys.map { |name| "#{name}: #{refused.fetch(name, name)}" }, out.lines(chomp: true)
  end

  # The timer leaves on what it doesn't know of yet.
  def test_no_walk_starts_when_the_time_runs_out_while_its_hooks_go_on
    walked = false
    asked = Watch.instance_method(:with)
    Watch.define_method(:with) { |hooks, &walks| asked.bind_call(self, hooks) { sleep 0.001 until TimeLimit.here.instance_variable_get(:@late); walks.call } }

    assert_nil(TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + 2).run { Exploration.paths(:a) { walked = true } })
    refute walked
    assert_equal 0, hooks_on
  ensure
    Watch.define_method(:with, asked)
    Watch.send(:private, :with)
  end

  # An app's error with a `backtrace` of its own: Ruby asks it inside `raise`, and there a stop ends Ruby in any hook, also
  # in one on a method that Ruby writes in Ruby, as Queue#pop.
  def test_a_stop_in_a_hook_on_one_method_does_no_harm
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", <<~RUBY)
      require "pinky/internal/proof"
      include Pinky::Internal::Prover
      $looks = 0
      $endless = false
      Watch.singleton_class.prepend(Module.new { def hearing?(...) = super.tap { $looks += 1 } })
      Watch::OneMethod.prepend(Module.new { def method_id = ((sleep 0.001 until $looks >= 2 if $endless); super) })
      asks = Watch.class_eval("IN_RUBY").find { |method| method.owner == Queue && method.arity <= 0 }
      mine = Class.new(StandardError) { define_method(:backtrace) { $endless = true; asks.bind_call(Queue.new([1])); super() } }
      Watch.prepend(Module.new { private def called(event) = event.is_a?(Watch::OneMethod) ? event.method_id : nil })
      until $endless
        TimeLimit.new(Process.clock_gettime(Process::CLOCK_MONOTONIC) + #{SECONDS}).run do
          Exploration.paths(:a) { loop { raise mine rescue nil } }
        end
      end
      puts "went on"
    RUBY

    assert status.success?, err
    assert_equal "went on\n", out
  end

  # The code holds the stop back itself, so it never arrives in there. The timer must not wait for it for ever: the hooks go
  # on again, and Watch stops the code where it waits.
  def test_code_that_holds_the_stop_back_is_still_stopped_where_it_waits
    ended = Thread.new { nil }.tap(&:join)

    with_longest_wait(0.2) { assert_nil(stopped { Thread.handle_interrupt(Interrupt => :never) { Thread.pass while ended } }) }
    assert_equal 0, hooks_on
    refute(Thread.list.any? { |thread| thread != Thread.current && thread.backtrace.to_a.any? { |line| line.include?("time_limit.rb") } })
  end
end
