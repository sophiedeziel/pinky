# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

# `pnk check` on code that runs out of time and then waits for ever, or starts a thread that does (#220). A guard keeps the
# endless code out of every real call, so the check has to end, with its report. Each check runs with a tenth of Pinky's
# time limits (support/short_limits.rb), so no case waits for the real ones (#526).
class CheckStoppedCodeTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "-r#{__dir__}/support/short_limits.rb",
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
    "a pop after an enumerator that yielded" => "Enumerator.new { |all| #{NEVER} { all << 1 } }.next; sleep 0.6; Queue.new.pop",
    "a pop after a fiber that yielded" => "Fiber.new { #{NEVER} { Fiber.yield } }.resume; #{THERE}Queue.new.pop",
    "a new thread after a fiber that yielded" => "Fiber.new { #{NEVER} { Fiber.yield } }.resume; #{THERE}Thread.new { sleep }",
    "a pop after a fiber in a fiber that yielded" => "Fiber.new { Fiber.new { #{NEVER} { Fiber.yield } }.resume }.resume; #{THERE}Queue.new.pop"
  }.transform_keys { |kind| "#{kind}, with the stop held back" }.freeze
  # The first stop often gets lost here: it comes while Ruby asks the error for its backtrace.
  # The code rescues each stop and starts again (#175).
  GOES_ON = {
    "errors with a backtrace that raises" => "loop { begin; raise Slow; rescue Slow; end }",
    "a loop retried on Interrupt" => "begin; loop { }; rescue Interrupt; retry; end",
    "a loop of errors retried on Interrupt" => "begin; loop { begin; raise ArgumentError; rescue ArgumentError; end }; rescue Interrupt; retry; end",
    "a loop retried on Exception" => "begin; loop { }; rescue Exception; retry; end"
  }.freeze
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

  # The code runs in a child process, which is ended in the middle of its cleanup (#398). The module after it breaks its rule,
  # unless `$off` leaked out of the child. The code goes into its cleanup at once: a child is ended with SIGKILL, so a cleanup
  # after a loop that never ends would never start. Each cleanup leaves a file as it starts, and one more that it never
  # reaches, so the test sees that the stop came in the middle of it.
  CLOCK = "Process.clock_gettime(Process::CLOCK_MONOTONIC)"
  CUT = {
    "a global that is never put back" => "File.write('cleaning', ''); nil while true; $off = false; File.write('cleaned', '')",
    "lines and a marker" => "File.write('cleaning', ''); loop { File.write('lines', '.', mode: 'a') }; File.write('cleaned', ''); $off = false"
  }.freeze
  AFTER = <<~'RUBY'
    $off = false
    module Zed
      extend Pinky::BoundedContext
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

  def test_code_whose_cleanup_was_cut_short_leaves_nothing_behind
    CUT.to_h { |kind, code| [kind, Thread.new { check("$off = true; begin; nil; ensure; #{code}; end", AFTER) }] }.each do |kind, running|
      out, status, contracts, left = running.value

      assert_equal 1, status&.exitstatus, "#{kind}: #{out}"
      assert_includes out, "A rule breaks", kind
      assert_empty contracts, kind
      assert_equal [true, false], [left.include?("cleaning"), left.include?("cleaned")], kind
    end
  end

  # A cleanup that finishes changes nothing either: it leaves its file at its end.
  def test_a_short_cleanup_leaves_nothing_behind
    { "at once" => "$off = false", "after 30 lines" => "30.times { File.write('lines', '.', mode: 'a') }; $off = false" }.each do |kind, code|
      out, status, _, left = check("$off = true; begin; nil; ensure; #{code}; File.write('cleaned', ''); end", AFTER)

      assert_equal 1, status&.exitstatus, "#{kind}: #{out}"
      assert_includes out, "A rule breaks", kind
      assert_includes left, "cleaned", kind
    end
  end

  # The rows of #398: what the stopped code leaves behind in memory stays in its child process, so the module after it is
  # still seen to break its rule. Each twin has a module after it that keeps its rule, and passes.
  LEFT = {
    "a global, then a loop" => "$off = true; nil while true; $off = false",
    "a cleanup that would put the global back" => "$off = true; begin; nil; ensure; from = #{CLOCK}; nil while #{CLOCK} - from < 1.2; $off = false; end",
    "the stop held back, and let in in a backtrace" =>
      "$off = true; Thread.handle_interrupt(Interrupt => :never) { nil until Thread.pending_interrupt?; begin; raise LetIn; rescue LetIn; end; $off = false }",
    "a constant's contents" => "SWITCH[:off] = true; nil while true"
  }.freeze
  LET_IN = <<~'RUBY'
    class LetIn < StandardError
      def backtrace = Thread.handle_interrupt(Interrupt => :immediate) { [1].first && super() }
    end
    SWITCH = {}
  RUBY

  def test_what_stopped_code_leaves_behind_doesnt_reach_the_rest_of_the_check
    broken = AFTER.sub("$off ? 0 : -1", "$off || SWITCH[:off] ? 0 : -1")
    kept = AFTER.sub("$off ? 0 : -1", "0")
    runs = LEFT.flat_map do |kind, code|
      [[kind, 1, Thread.new { check(code, LET_IN + broken) }], ["#{kind}, twin", 0, Thread.new { check(code, LET_IN + kept) }]]
    end

    runs.each do |kind, code, running|
      out, status, contracts = running.value

      assert_equal code, status&.exitstatus, "#{kind}: #{out}"
      assert_includes out, code.zero? ? "The check passed" : "A rule breaks", kind
      assert_equal(code.zero? ? %w[bank.json zed.json] : [], contracts.sort, kind)
    end
  end

  # The rule of #175. A walk gives the revision a value that no real note has, and the rule never ends for it. No call with a
  # time limit runs it: the prover follows it into the loop (Assumed.gap), so it is the walk that is stopped.
  NOTES = <<~'RUBY'
    require "pinky"
    module Notes
      extend Pinky::BoundedContext
      exposes :write
      class Written < Pinky::Event; end
      class Note < Pinky::Aggregate
        field :revision, Integer
        invariant("the note is numbered") do |n|
          %s if n.revision.to_s != "1"
          true
        rescue %s
          retry
        end
        evolve { creates(Written) { |_| new(revision: 1) } }
      end
      class Write < Pinky::Operation
        creates Note
        emits Written
        def decide(_input) = [Written.new]
      end
    end
  RUBY

  # The check of the rule that doesn't end ends too, with no answer: the walk that was stopped may have changed anything.
  # Its twin that ends is searched.
  def test_a_rule_that_never_ends_for_an_unknown_value_leaves_no_answer
    runs = { "loops" => "loop { }", "twin" => "nil" }.transform_values { |code| Thread.new { check_app(format(NOTES, code, "Interrupt")) } }

    runs.each do |kind, running|
      out, status, = running.value

      refute_nil status, "#{kind}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      refute_predicate status, :signaled?, kind
    end
    out, status, = runs["loops"].value

    assert_equal 2, status.exitstatus, out
    assert_match(/^No level in this report can be trusted: the code of "the note is numbered" at app\.rb:\d+ ran for more than 1 seconds in a walk/, out)
    assert_match(/^Next: make that code end for every value, also one that no real state has\.$/, out)
    assert_match(/A very busy machine can also cause this\. If so, run the check again when the machine is less busy\.$/, out)
    assert_match(/^Notes: 1 rule, 1 searched$/, runs["twin"].value.first)
  end

  # A walk that only the prover takes sets a global and never ends, and is stopped. In production Zed's rule breaks, but
  # after the stop its decide reads the global as the walk left it (the review of #474). So the check has no answer, and writes
  # no contract, also when Bank accepts :searched. The twin, with no stop, finds the break.
  STOPS = <<~'RUBY'
    require "pinky"
    $off = false
    module Bank
      extend Pinky::BoundedContext
      exposes :open, :move
      class Opened < Pinky::Event; end
      class Moved < Pinky::Event; field :amount, Integer; end
      class Account < Pinky::Aggregate
        field :balance, Integer
        invariant("the balance is never negative"%s) { |a| if a.balance > 1_000_000_000 then %s end; a.balance >= 0 }
        evolve { creates(Opened) { |_| new(balance: 0) }; on(Moved) { |a, e| a.with(balance: a.balance + e.amount) } }
      end
      class Open < Pinky::Operation; creates Account; emits Opened; def decide(_) = [Opened.new]; end
      class Move < Pinky::Operation; changes Account; emits Moved; def decide(_, _i) = [Moved.new(amount: 0)]; end
    end
  RUBY

  # With its cleanup, the stop lands there and $off is put back: the break is found, and stays, beside the lack of an answer.
  def test_what_a_stopped_walk_left_behind_leaves_no_answer
    accepted = ", accept: :searched, because: \"only the prover reaches the loop\""
    runs = {
      "stopped" => ["", "$off = true; nil while true", 2],
      "stopped, accepted as searched" => [accepted, "$off = true; nil while true", 2],
      "stopped, with its cleanup" => ["", "$off = true; begin; nil while true; ensure; $off = false; end", 1],
      "twin" => ["", "nil", 1],
      "twin, accepted as searched" => [accepted, "nil", 1]
    }.transform_values { |accept, body, code| [body, code, Thread.new { check_app(format(STOPS, accept, body) + AFTER) }] }

    runs.each do |kind, (body, code, running)|
      out, status, contracts = running.value

      assert_equal code, status&.exitstatus, "#{kind}: #{out}"
      assert_empty contracts, kind
      assert_equal code == 1, out.include?("A rule breaks"), kind
      stopped = /^No level in this report can be trusted: the code of "the balance is never negative" at app\.rb:10 /
      body == "nil" ? refute_match(stopped, out, kind) : assert_match(stopped, out, kind)
      # Zed was checked after the stop, in a proof of its own.
      assert_match(/^Zed: 1 rule, 1 checked at runtime only$/, out, kind) unless body == "nil"
    end
  end

  # It rescues the stop too, and nothing else can end it in the same process: the check ends, with no answer.
  def test_a_walk_that_rescues_its_stop_ends_the_check
    out, status, = check_app(format(NOTES, "loop { }", "Exception"))

    assert_equal 2, status&.exitstatus, out
    assert_match(/^No answer: the app's code at .*app\.rb:\d+.* ran for more than 0.5 seconds after Pinky stopped it/, out)
    assert_match(/^Next: make that code end for every value/, out)
  end

  # The loop of #475, for a real value: the search gives n -1, and counting down to 0 never reaches it. In a rule, a guard or
  # decide, each with its twin that ends. The search plays the call before any walk, so nothing else stops it. Then the same
  # loop in decide behind a guard that keeps n from being negative, which the search plays without its guard, and in decide
  # played through a flow.
  COUNTER = <<~'RUBY'
    require "pinky"
    module Counter
      extend Pinky::BoundedContext
      %s
      class Opened < Pinky::Event; end
      class Counted < Pinky::Event; field :n, Integer; end
      class Count < Pinky::Aggregate
        field :n, Integer
        invariant("the count ends") { |c| n = c.n; %s; true }
        evolve { creates(Opened) { |_| new(n: 0) }; on(Counted) { |c, e| c.with(n: e.n) } }
      end
      class Open < Pinky::Operation; creates Count; emits Opened; def decide(_) = [Opened.new]; end
      class Set < Pinky::Operation
        changes Count
        emits Counted
        input { field :n, Integer }
        requires("the count ends", refusal: :endless) { |_c, input| n = input.n; %s; true }
        def decide(_c, input)
          n = input.n
          %s
          [Counted.new(n: input.n)]
        end
      end
      class Step < Pinky::Flow; part Set; end
    end
  RUBY
  ENDLESS = "n -= 1 until n == 0"
  ENDS = "n -= 1 until n <= 0"

  def test_code_that_never_ends_for_a_real_value_leaves_the_search_with_no_answer
    own = "exposes :open, :set"
    places = {
      "rule" => [own, "%s", "nil", "nil"],
      "guard" => [own, "nil", "%s", "nil"],
      "decide" => [own, "nil", "nil", "%s"],
      "decide behind a guard" => [own, "nil", "next false if n.negative?", "%s"],
      "decide in a flow" => ["exposes :open, :step; exposes :set, to: :flows", "nil", "nil", "%s"]
    }
    runs = places.flat_map do |place, codes|
      { place => ENDLESS, "#{place}, twin" => ENDS }.map do |kind, code|
        [kind, Thread.new { check_app(format(COUNTER, *codes.map { |one| one.sub("%s", code) })) }]
      end
    end

    hung = runs.filter_map { |kind, running| kind if running.value[1].nil? }
    assert_empty hung, "still running after #{LONGEST} seconds"
    runs.each do |kind, running|
      out, status, contracts = running.value
      stopped = /^No answer: the app's code at .*app\.rb:\d+.* ran for more than 1 seconds in the search, in this run: /
      if kind.end_with?("twin")
        refute_match(stopped, out, kind)
        next
      end

      assert_equal 2, status.exitstatus, "#{kind}: #{out}"
      assert_match(stopped, out, kind)
      assert_match(/n: -1/, out, kind)
      assert_match(/A very busy machine can also cause this/, out, kind)
      assert_match(/^Next: make that code end for every value that reaches it\.$/, out, kind)
      assert_empty contracts, kind
    end
  end

  # The loop of #492 is in a postcondition that loops for a count above 100, which breaks the invariant. The search never
  # gives more than 2, and the walk of the invariant judges it alone. So only the proof's replay of what Z3 found, n: 101,
  # reaches the loop: in a run of operations, and in a run of a flow that has the creation as a part. Each has its twin,
  # whose loop ends, and breaks its rule.
  REPLAYED = <<~'RUBY'
    require "pinky"
    module Counter
      extend Pinky::BoundedContext
      %s
      class Opened < Pinky::Event; field :n, Integer; end
      class Counted < Pinky::Event; field :n, Integer; end
      class Count < Pinky::Aggregate
        field :n, Integer
        invariant("the count is at most 100") { |c| c.n <= 100 }
        evolve { creates(Opened) { |e| new(n: e.n) }; on(Counted) { |c, e| c.with(n: e.n) } }
      end
      class Open < Pinky::Operation
        creates Count
        emits Opened
        input { field :n, Integer }
        %s
        def decide(input) = [Opened.new(n: input.n)]
      end
      class Set < Pinky::Operation
        changes Count
        emits Counted
        input { field :n, Integer }
        %s
        def decide(_c, input) = [Counted.new(n: input.n)]
      end
      class Start < Pinky::Flow; part Open; end
    end
  RUBY

  def test_code_that_never_ends_for_a_value_that_z3_found_leaves_no_answer
    rule = ->(code) { "ensures(\"the count ends\") { |*, input| n = input.n; #{code}; true }" }
    places = {
      "a run of operations" => ["exposes :open, :set", "", "%s"],
      "a run of a flow" => ["exposes :start, :set; exposes :open, to: :flows", "%s", ""]
    }
    runs = places.flat_map do |place, codes|
      { place => "nil while n > 100", "#{place}, twin" => "n -= 1 while n > 100" }.map do |kind, code|
        app = format(REPLAYED, *codes.map { |one| one.sub("%s", rule.call(code)) })
        [kind, Thread.new { check_app(app) }]
      end
    end

    runs.each do |kind, running|
      out, status, contracts = running.value

      refute_nil status, "#{kind}: the check was still running after #{LONGEST} seconds. It wrote:\n#{out}"
      if kind.end_with?("twin")
        assert_equal 1, status.exitstatus, "#{kind}: #{out}"
        assert_includes out, "A rule breaks", kind
        next
      end

      assert_equal 2, status.exitstatus, "#{kind}: #{out}"
      assert_match(/^No answer: the app's code at .*app\.rb:\d+.* ran for more than 1 seconds when the proof played again values that Z3 found, in this run: .*n: 101/, out, kind)
      assert_match(/A very busy machine can also cause this/, out, kind)
      assert_match(/^Next: make that code end for every value that reaches it\.$/, out, kind)
      assert_empty contracts, kind
    end
  end

  # What it wrote and how it ended, or nil when it had to be stopped, its contract files, and the names of what is in its folder.
  def check(code, after = "") = check_app(format(APP, code) + after)

  def check_app(app, longest = LONGEST)
    Dir.mktmpdir("pnk-stopped") do |folder|
      File.write("#{folder}/app.rb", app)
      File.write("#{folder}/pinky.yml", "search:\n  steps: 2\n  per_kind: 1\n")
      Open3.popen2e({ "HOME" => folder }, *PNK, chdir: folder) do |input, output, running|
        input.close
        text = Thread.new { output.read }
        ended = running.join(longest)
        Process.kill(:KILL, running.pid) unless ended
        left = Dir.children(folder)
        [text.value, (running.value if ended), left.include?("contracts") ? Dir.children("#{folder}/contracts") : [], left]
      end
    end
  end
end
