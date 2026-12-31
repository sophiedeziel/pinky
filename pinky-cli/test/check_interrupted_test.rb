# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

# Ctrl-C while `pnk check` walks code that never ends (#312). Ruby's own Interrupt could land in one of the walk's hooks and
# end Ruby with "exception reentered", and code that rescued it let the check pass. The signal is real, and sent to pnk in a
# process of its own. Where it lands is a race, so each case runs several times.
class CheckInterruptedTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "#{ROOT}/pinky-cli/exe/pnk", "check"].freeze
  # In seconds. Only a check that hangs comes near it.
  LONGEST = 120
  RUNS = 3
  ENDLESS = {
    "a plain loop" => "nil while true",
    "a loop that raises and rescues" => "loop { begin; raise ArgumentError; rescue ArgumentError; end }",
    "a loop that rescues the Interrupt" => "begin; nil while true; rescue Interrupt; end"
  }.freeze
  # A guard keeps the endless code out of every real call, so only the proof runs it. It leaves a file once it has started.
  APP = <<~'RUBY'
    require "pinky"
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
          File.write("started", "")
          %s
        end
      end
    end
  RUBY

  # All at once, since they mostly wait. Each run waits a little longer after the code started.
  def test_ctrl_c_ends_the_check_with_a_short_message_and_no_answer
    runs = ENDLESS.flat_map { |kind, code| Array.new(RUNS) { |run| ["#{kind}, run #{run + 1}", Thread.new { check(code, after: 0.5 * run) }] } }

    runs.each do |kind, running|
      out, status, contracts = running.value

      refute_nil status, "#{kind}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      assert_equal "INT", Signal.signame(status.termsig.to_i), "#{kind}: #{status.inspect}\n#{out}"
      assert_equal "The check was stopped with Ctrl-C, so it has no answer, and wrote no contract.\n" \
                   "Next: run pnk check again, and let it end.\n", out, kind
      assert_empty contracts, kind
    end
  end

  # It rescues the stops of its time limit too, so only a second Ctrl-C ends it.
  def test_a_second_ctrl_c_ends_code_that_rescues_every_stop
    out, status, contracts = check("loop { begin; nil while true; rescue Interrupt; end }", after: 0.5, again: 2)

    refute_nil status, "the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
    assert_equal "INT", Signal.signame(status.termsig.to_i), "#{status.inspect}\n#{out}"
    refute_includes out, "exception reentered"
    assert_empty contracts
  end

  def test_a_check_that_nobody_stops_passes
    out, status, contracts = check("nil")

    assert_equal 0, status&.exitstatus, out
    assert_includes out, "The check passed"
    assert_equal ["bank.json"], contracts
  end

  # What it wrote, how it ended, or nil when it had to be killed, and its contract files. With `after`, a SIGINT that many
  # seconds after the endless code started, and with `again` another one that many seconds later.
  def check(code, after: nil, again: nil)
    Dir.mktmpdir("pnk-interrupted") do |folder|
      File.write("#{folder}/app.rb", format(APP, code))
      File.write("#{folder}/pinky.yml", "search:\n  steps: 2\n  per_kind: 1\n")
      Open3.popen2e({ "HOME" => folder }, *PNK, chdir: folder) do |input, output, running|
        input.close
        text = Thread.new { output.read }
        interrupt(running, "#{folder}/started", after) if after
        interrupt(running, "#{folder}/started", again) if again
        ended = running.join(LONGEST)
        Process.kill(:KILL, running.pid) unless ended
        [text.value, (running.value if ended), Dir.children(folder).include?("contracts") ? Dir.children("#{folder}/contracts") : []]
      end
    end
  end

  def interrupt(running, started, after)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LONGEST
    sleep 0.05 until File.exist?(started) || !running.alive? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    sleep after
    Process.kill(:INT, running.pid) if running.alive?
  end
end
