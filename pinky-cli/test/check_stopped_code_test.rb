# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

# `pnk check` on code that runs out of time and then waits for ever, or starts a thread that does (#220). A guard keeps the
# endless code out of every real call, so the check has to end, with its report. In a file of its own, since each case takes
# the whole time that Pinky gives a rule.
class CheckStoppedCodeTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "#{ROOT}/pinky-cli/exe/pnk", "check"].freeze
  # A second stop after half a second, and not after 10 (support/stops_sooner.rb).
  SOONER = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "-r#{__dir__}/support/stops_sooner",
            "#{ROOT}/pinky-cli/exe/pnk", "check"].freeze
  # In seconds. Only a check that hangs comes near it.
  LONGEST = 180
  STOPPED = {
    "nothing" => "nil",
    "a pop" => "Queue.new.pop",
    "a sleep" => "sleep",
    "a join on a thread from before" => "WORKER.join",
    "a join on a new thread" => "Thread.new { sleep }.join",
    "a new thread that sleeps" => "Thread.new { sleep }"
  }.transform_values { |code| "begin; nil while true; ensure; #{code}; end" }.freeze
  # The code holds the stop back itself, or leaves it held back, and goes on once the stop is there.
  NEVER = "Thread.handle_interrupt(Interrupt => :never)"
  THERE = "nil until Thread.pending_interrupt?; "
  HELD_BACK = {
    "a pop" => "#{NEVER} { #{THERE}Queue.new.pop }",
    "a new thread that sleeps" => "#{NEVER} { #{THERE}Thread.new { sleep } }",
    "a pop in a fiber" => "#{NEVER} { Fiber.new { #{THERE}Queue.new.pop }.resume }",
    "a join in a fiber" => "#{NEVER} { Fiber.new { #{THERE}WORKER.join }.resume }",
    "a new thread in a fiber" => "#{NEVER} { Fiber.new { #{THERE}Thread.new { sleep } }.resume }",
    "a pop in an enumerator" => "#{NEVER} { Enumerator.new { |all| #{THERE}all << Queue.new.pop }.next }",
    "a pop after an enumerator that yielded" => "Enumerator.new { |all| #{NEVER} { all << 1 } }.next; sleep 6; Queue.new.pop",
    "a pop after a fiber that yielded" => "Fiber.new { #{NEVER} { Fiber.yield } }.resume; #{THERE}Queue.new.pop",
    "a new thread after a fiber that yielded" => "Fiber.new { #{NEVER} { Fiber.yield } }.resume; #{THERE}Thread.new { sleep }",
    "a pop after a fiber in a fiber that yielded" => "Fiber.new { Fiber.new { #{NEVER} { Fiber.yield } }.resume }.resume; #{THERE}Queue.new.pop"
  }.transform_keys { |kind| "#{kind}, with the stop held back" }.freeze
  # The first stop often gets lost here: it comes while Ruby asks the error for its backtrace.
  GOES_ON = { "errors with a backtrace that raises" => "loop { begin; raise Slow; rescue Slow; end }" }.freeze
  APP = <<~'RUBY'
    require "pinky"
    WORKER = Thread.new { sleep }
    class Slow < StandardError
      def backtrace
        50.times { begin; raise ArgumentError; rescue ArgumentError; end }
        super
      end
    end
    module Bank
      extend Pinky::Module
      exposes :open, :move
      class Opened < Pinky::Event; end
      class Moved < Pinky::Event
        field :amount, Integer
      end
      class Account < Pinky::Aggregate
        field :balance, Integer
        invariant("the balance is never negative") { |account| account.balance >= 0 }
        evolve do
          creates(Opened) { |_| new(balance: 0) }
          on(Moved) { |account, event| account.with(balance: account.balance + event.amount) }
        end
      end
      class Open < Pinky::Operation
        creates Account
        emits Opened
        def decide(_input) = [Opened.new]
      end
      class Move < Pinky::Operation
        changes Account
        emits Moved
        input { field :size, Integer, min: 0 }
        requires("the size is at most 1000", refusal: :too_big, next: "Ask for less.") { |_account, input| input.size <= 1000 }
        def decide(_account, input)
          endless if input.size > 1000
          [Moved.new(amount: 0)]
        end

        private

        def endless
          %s
        end
      end
    end
  RUBY

  # All at once, since they mostly wait.
  def test_the_check_ends_whatever_the_code_does_after_it_was_stopped
    ended = STOPPED.merge(HELD_BACK, GOES_ON).to_h { |kind, code| [kind, Thread.new { check(code) }] }.transform_values(&:value)

    ended.each do |kind, (out, status)|
      refute_nil status, "#{kind}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      assert_match(/^Bank: 1 rule/, out, kind)
      refute_predicate status, :signaled?, kind
    end
  end

  # With a second stop after half a second, it comes in the middle of the cleanup. The module after it breaks its rule, unless `$off` was never put back.
  CLOCK = "Process.clock_gettime(Process::CLOCK_MONOTONIC)"
  CUT = {
    "a global that is put back after 3 seconds" => "from = #{CLOCK}; nil while #{CLOCK} - from < 3; $off = false",
    "30 lines and a marker" => "30.times { |i| File.write('lines', i.to_s, mode: 'a'); from = #{CLOCK}; nil while #{CLOCK} - from < 0.1 }; " \
                               "File.write('marker', ''); $off = false"
  }.freeze
  AFTER = <<~'RUBY'
    $off = false
    module Zed
      extend Pinky::Module
      exposes :open, :move
      class Opened < Pinky::Event; end
      class Moved < Pinky::Event
        field :amount, Integer
      end
      class Account < Pinky::Aggregate
        field :balance, Integer
        invariant("the balance stays positive") { |account| account.balance >= 0 }
        evolve do
          creates(Opened) { |_| new(balance: 0) }
          on(Moved) { |account, event| account.with(balance: account.balance + event.amount) }
        end
      end
      class Open < Pinky::Operation
        creates Account
        emits Opened
        def decide(_input) = [Opened.new]
      end
      class Move < Pinky::Operation
        changes Account
        emits Moved
        def decide(_account, _input) = [Moved.new(amount: $off ? 0 : -1)]
      end
    end
  RUBY

  def test_a_check_whose_cleanup_was_cut_short_has_no_answer
    CUT.to_h { |kind, code| [kind, Thread.new { check("$off = true; begin; nil while true; ensure; #{code}; end", AFTER, pnk: SOONER) }] }.each do |kind, running|
      out, status, contracts = running.value

      assert_equal 2, status&.exitstatus, "#{kind}: #{out}"
      assert_includes out, "had to be stopped more than once", kind
      refute_includes out, "The check passed", kind
      assert_empty contracts, kind
    end
  end

  # Only one that takes longer than the 10 seconds that Pinky waits before a second stop leaves no answer.
  def test_a_short_cleanup_is_left_to_finish
    { "at once" => "$off = false", "after 4 seconds" => "from = #{CLOCK}; nil while #{CLOCK} - from < 4; $off = false" }.each do |kind, code|
      out, status, = check("$off = true; begin; nil while true; ensure; #{code}; end", AFTER)

      assert_equal 1, status&.exitstatus, "#{kind}: #{out}"
      refute_includes out, "had to be stopped more than once", kind
    end
  end

  # What it wrote and how it ended, or nil when it had to be stopped.
  def check(code, after = "", pnk: PNK)
    Dir.mktmpdir("pnk-stopped") do |folder|
      File.write("#{folder}/app.rb", format(APP, code) + after)
      File.write("#{folder}/pinky.yml", "search:\n  steps: 2\n  per_kind: 1\n")
      Open3.popen2e({ "HOME" => folder }, *pnk, chdir: folder) do |input, output, running|
        input.close
        text = Thread.new { output.read }
        ended = running.join(LONGEST)
        Process.kill(:KILL, running.pid) unless ended
        [text.value, (running.value if ended), Dir.children(folder).include?("contracts") ? Dir.children("#{folder}/contracts") : []]
      end
    end
  end
end
