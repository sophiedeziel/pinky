# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

# Ctrl-C while `pnk check` walks code that never ends (#312). Ruby's own Interrupt could land in one of the walk's hooks and
# end Ruby with "exception reentered", and code that rescued it let the check pass. Also while the app's code loads a file,
# where Pinky's hook for read files is on, while the check writes its signatures and contracts (#420), and while it prints
# its report (#452), and when it ends Z3 too (#461). The signal is real, and sent to
# pnk in a process of its own. Where it lands is a race, so each case runs several times.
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
      extend Pinky::BoundedContext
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

  # A real call loads a file again and again, out of any walk.
  LOADS = <<~'RUBY'
    require "pinky"
    module Bank
      extend Pinky::BoundedContext
      exposes :open
      class Opened < Pinky::Event; end
      class Account < Pinky::Aggregate
        field :balance, Integer
        evolve { creates(Opened) { |_| new(balance: 0) } }
      end
      class Open < Pinky::Operation
        creates Account
        emits Opened
        def decide(_input)
          File.write("started", "")
          loop { load "#{__dir__}/part.rb" }
        end
      end
    end
  RUBY
  # Two modules, so two contracts.
  TWO = <<~'RUBY'
    require "pinky"
    module Bank
      extend Pinky::BoundedContext
      exposes :open
      class Opened < Pinky::Event; end
      class Account < Pinky::Aggregate
        field :balance, Integer
        evolve { creates(Opened) { |_| new(balance: 0) } }
      end
      class Open < Pinky::Operation
        creates Account
        emits Opened
        def decide(_input) = [Opened.new]
      end
    end
    module Shop
      extend Pinky::BoundedContext
      exposes :open
      class Opened < Pinky::Event; end
      class Account < Pinky::Aggregate
        field :balance, Integer
        evolve { creates(Opened) { |_| new(balance: 0) } }
      end
      class Open < Pinky::Operation
        creates Account
        emits Opened
        def decide(_input) = [Opened.new]
      end
    end
  RUBY
  # Its rule waits in each sample, so the proof asks Z3 for more than a second after its first question, however fast the
  # machine is. Ctrl-C reaches Z3 too, which ends at once (#461).
  SLOW_PROOF = format(APP, "nil").sub(
    'invariant("the balance is never negative") { |account| account.balance >= 0 }',
    'invariant("the balance is never negative", accept: :searched, because: "a test") { |account| sleep(0.4) && account.balance.to_s != "-1" }'
  )
  # Before pnk, so that it leaves a file "asking" once the proof first asks Z3 (support/z3_asked.rb).
  Z3_ASKED = ["-r#{__dir__}/support/z3_asked"].freeze
  # Before pnk, so that it says how far it is at once, as on a busy machine (support/progress_at_once.rb).
  AT_ONCE = ["-r#{__dir__}/support/progress_at_once"].freeze
  # Before pnk, so that it waits once it has put its first contract in place (support/slow_writes.rb).
  SLOW = ["-r#{__dir__}/support/slow_writes"].freeze
  # The same, for the report (support/slow_report.rb).
  SLOW_REPORT = ["-r#{__dir__}/support/slow_report"].freeze
  # A file of Pinky's that doesn't match the code.
  OLD_SIGNATURES = "# Written by Pinky\nmodule Bank\nend\n"
  STOPPED = "The check was stopped with Ctrl-C, so it has no answer, and wrote no contract and no signatures.\n" \
            "Next: run pnk check again, and let it end.\n"
  # How far a long check is, on standard error, after a few seconds. A busy machine gets there before the Ctrl-C, so the
  # tests leave these lines out, and only these (#503).
  PROGRESS = /\A(?:Searching \w[\w:, ]*: [\d,]+ states so far, \d+ of \d+ steps covered\.|Proving \w[\w:, ]*: \d+ of \d+ steps, each an operation against a rule\.|Looking for checks that check nothing in \w[\w:, ]*\.)\n\z/

  # All at once, since they mostly wait. Each run waits a little longer after the code started.
  def test_ctrl_c_ends_the_check_with_a_short_message_and_no_answer
    runs = ENDLESS.flat_map { |kind, code| Array.new(RUNS) { |run| ["#{kind}, run #{run + 1}", Thread.new { check(code, after: 0.5 * run) }] } }

    runs.each do |kind, running|
      out, status, contracts = running.value

      refute_nil status, "#{kind}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      assert_equal "INT", Signal.signame(status.termsig.to_i), "#{kind}: #{status.inspect}\n#{out}"
      assert_equal STOPPED, out, kind
      assert_empty contracts, kind
    end
  end

  # Ruby's own Interrupt could land in the hook that hears each file the app's code reads.
  def test_ctrl_c_while_the_app_loads_a_file_ends_the_check_with_a_short_message
    runs = Array.new(RUNS * 3) { |run| ["run #{run + 1}", Thread.new { check(nil, app: LOADS, after: 0.2 * run) }] }

    runs.each do |run, running|
      out, status, contracts = running.value

      refute_nil status, "#{run}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      assert_equal "INT", Signal.signame(status.termsig.to_i), "#{run}: #{status.inspect}\n#{out}"
      assert_equal STOPPED, out, run
      assert_empty contracts, run
    end
  end

  # A file read while the check runs leaves it no answer (#229).
  def test_a_check_whose_code_loads_a_file_once_has_no_answer
    out, status, contracts = check(nil, app: LOADS.sub('loop { load "#{__dir__}/part.rb" }', 'load "#{__dir__}/part.rb"; [Opened.new]'))

    assert_equal 2, status&.exitstatus, out
    assert_includes out, "it read part.rb while it ran"
    assert_empty contracts
  end

  # The check has its answer by then. It writes every contract, and says so.
  def test_ctrl_c_while_the_contracts_are_written_writes_them_all_and_says_so
    runs = Array.new(RUNS) { |run| ["run #{run + 1}", Thread.new { check(nil, app: TWO, before: SLOW, after: 0.3 * run, started: "writing") }] }

    runs.each do |run, running|
      out, status, contracts = running.value

      refute_nil status, "#{run}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      assert_equal "INT", Signal.signame(status.termsig.to_i), "#{run}: #{status.inspect}\n#{out}"
      assert_equal "The check was stopped with Ctrl-C after it ended, so it shows no report. It passed, and its signatures and contracts are up to date.\n" \
                   "Next: run pnk check again to see the report.\n", out, run
      assert_equal ["bank.json", "shop.json"], contracts.sort, run
    end
  end

  # A check whose signatures were out of date writes them, and fails, so it writes no contract.
  def test_ctrl_c_while_old_signatures_are_written_says_so
    runs = Array.new(RUNS) do |run|
      ["run #{run + 1}", Thread.new { check(nil, app: TWO, before: SLOW, env: { "SLOW_FOLDER" => "pinky" }, signatures: OLD_SIGNATURES, after: 0.3 * run, started: "writing") }]
    end

    runs.each do |run, running|
      out, status, contracts, signatures = running.value

      refute_nil status, "#{run}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      assert_equal "INT", Signal.signame(status.termsig.to_i), "#{run}: #{status.inspect}\n#{out}"
      assert_equal "The check was stopped with Ctrl-C after it ended, so it shows no report. Its signatures didn't match the app's code, " \
                   "so it brought them up to date. It wrote no contract.\nNext: run pnk check again to see the report.\n", out, run
      assert_empty contracts, run
      refute_equal OLD_SIGNATURES, signatures, run
    end
  end

  def test_a_check_with_old_signatures_that_nobody_stops_writes_them_and_fails
    out, status, contracts, signatures = check(nil, app: TWO, before: SLOW, env: { "SLOW_FOLDER" => "pinky" }, signatures: OLD_SIGNATURES)

    assert_equal 1, status&.exitstatus, out
    assert_includes out, "The signatures didn't match the app's code"
    assert_empty contracts
    refute_equal OLD_SIGNATURES, signatures
  end

  # The first line of the report is out by then.
  def test_ctrl_c_while_the_report_prints_says_it_may_be_cut_short
    first = check(nil, app: TWO, before: SLOW_REPORT).first.lines.first
    runs = Array.new(RUNS) { |run| ["run #{run + 1}", Thread.new { check(nil, app: TWO, before: SLOW_REPORT, after: 0.3 * run, started: "printing") }] }

    runs.each do |run, running|
      out, status, contracts = running.value

      refute_nil status, "#{run}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      assert_equal "INT", Signal.signame(status.termsig.to_i), "#{run}: #{status.inspect}\n#{out}"
      assert_equal "#{first}The check was stopped with Ctrl-C while it showed the report, so the report may be cut short. " \
                   "It passed, and its signatures and contracts are up to date.\nNext: run pnk check again to see the whole report.\n", out, run
      assert_equal ["bank.json", "shop.json"], contracts.sort, run
    end
  end

  def test_a_report_that_prints_slowly_and_nobody_stops_is_whole
    out, status, contracts = check(nil, app: TWO, before: SLOW_REPORT)

    assert_equal 0, status&.exitstatus, out
    assert_operator out.lines.size, :>, 1, out
    assert_includes out, "The check passed"
    assert_equal ["bank.json", "shop.json"], contracts.sort
  end

  def test_a_check_that_writes_slowly_and_nobody_stops_passes
    out, status, contracts = check(nil, app: TWO, before: SLOW)

    assert_equal 0, status&.exitstatus, out
    assert_includes out, "The check passed"
    assert_equal ["bank.json", "shop.json"], contracts.sort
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

  # A real Ctrl-C goes to every process of the check, Z3 too. It comes once the proof has asked Z3, and at other times after
  # that, since where it lands is a race.
  def test_ctrl_c_that_also_ends_z3_ends_the_check_with_a_short_message
    runs = Array.new(RUNS * 2) { |run| ["run #{run + 1}", Thread.new { check(nil, app: SLOW_PROOF, before: Z3_ASKED, group: true, after: 0.1 * run, started: "asking") }] }

    runs.each do |run, running|
      out, status, contracts, _, signalled = running.value

      assert signalled, "#{run}: the check ended before the proof asked Z3, or before the stop. It wrote:\n#{out}"
      refute_nil status, "#{run}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      assert_equal "INT", Signal.signame(status.termsig.to_i), "#{run}: #{status.inspect}\n#{out}"
      assert_equal STOPPED, out, run
      assert_empty contracts, run
    end
  end

  # As on a busy machine: the check says how far it is before the Ctrl-C lands.
  def test_ctrl_c_that_also_ends_z3_after_the_progress_lines_ends_the_check_with_a_short_message
    runs = Array.new(RUNS) { |run| ["run #{run + 1}", Thread.new { check(nil, app: SLOW_PROOF, before: Z3_ASKED + AT_ONCE, group: true, after: 0.2 * run, started: "asking", all: true) }] }

    runs.each do |run, running|
      out, status, contracts, _, signalled = running.value
      progress, rest = out.lines.partition { |line| line.match?(PROGRESS) }

      assert signalled, "#{run}: the check ended before the proof asked Z3, or before the stop. It wrote:\n#{out}"
      assert_equal "INT", Signal.signame(status.termsig.to_i), "#{run}: #{status.inspect}\n#{out}"
      refute_empty progress, "#{run}: the check said nothing of how far it was. It wrote:\n#{out}"
      assert_equal STOPPED, rest.join, run
      assert_empty contracts, run
    end
  end

  def test_a_check_whose_proof_asks_z3_for_seconds_and_nobody_stops_passes
    out, status, contracts, _, _, left = check(nil, app: SLOW_PROOF, before: Z3_ASKED, group: true)

    assert_includes left, "asking", "the proof never asked Z3. It wrote:\n#{out}"
    assert_equal 0, status&.exitstatus, out
    assert_includes out, "The check passed"
    assert_equal ["bank.json"], contracts
  end

  # What it wrote, how it ended, or nil when it had to be killed, its contract files, the text of sig/pinky/bank.rbs, whether
  # the first SIGINT was sent after the file `started` was there, and the names of what it left in the app's folder.
  # With `after`, a SIGINT that many seconds after the file `started` is there, and with `again` another one that many
  # seconds later. `before` goes to Ruby before pnk, and `signatures` is the first text of sig/pinky/bank.rbs. With `group`,
  # pnk has a process group of its own, and the SIGINT goes to all of it, as Ctrl-C does in a terminal. What it wrote leaves
  # out the lines that say how far it is, unless `all`.
  def check(code, app: format(APP, code), before: [], env: {}, signatures: nil, after: nil, again: nil, started: "started", group: false, all: false)
    Dir.mktmpdir("pnk-interrupted") do |folder|
      File.write("#{folder}/app.rb", app)
      if signatures
        Dir.mkdir("#{folder}/sig")
        Dir.mkdir("#{folder}/sig/pinky")
        File.write("#{folder}/sig/pinky/bank.rbs", signatures)
      end
      File.write("#{folder}/part.rb", "PART = 1 unless defined?(PART)\n")
      File.write("#{folder}/pinky.yml", "search:\n  steps: 2\n  per_kind: 1\n")
      Open3.popen2e({ "HOME" => folder, **env }, PNK.first, *before, *PNK.drop(1), chdir: folder, pgroup: group) do |input, output, running|
        input.close
        text = Thread.new { output.read }
        signalled = interrupt(running, "#{folder}/#{started}", after, group) if after
        interrupt(running, "#{folder}/#{started}", again, group) if again
        ended = running.join(LONGEST)
        Process.kill(:KILL, running.pid) unless ended
        signed = File.read("#{folder}/sig/pinky/bank.rbs") if File.exist?("#{folder}/sig/pinky/bank.rbs")
        left = Dir.children(folder)
        out = all ? text.value : text.value.lines.grep_v(PROGRESS).join
        [out, (running.value if ended), left.include?("contracts") ? Dir.children("#{folder}/contracts") : [], signed, signalled, left]
      end
    end
  end

  def interrupt(running, started, after, group)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + LONGEST
    sleep 0.05 until File.exist?(started) || !running.alive? || Process.clock_gettime(Process::CLOCK_MONOTONIC) > deadline
    return false unless File.exist?(started)

    sleep after
    return false unless running.alive?

    Process.kill(:INT, group ? -running.pid : running.pid)
    true
  end
end
