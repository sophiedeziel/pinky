# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "timeout"
require "pinky/internal/proof"
require_relative "support/levels"
require_relative "support/moved_clock"

# The levels of rules and guards that take too long: those that loop, and those that outlast the time that Pinky gives a
# rule. The time is a clock that the app's code moves (support/moved_clock.rb), so no test waits for a real limit (#526):
# code that is too slow moves it past the limit, and then waits until Pinky ends it.
class LevelsInTimeTest < Minitest::Test
  include LevelsHelp
  include OnAMovedClock

  # Without its guard, the loop runs for as long as the input says: the proof must still end.
  def test_a_guard_that_bounds_a_loop_doesnt_hang_the_proof
    mod = bank(exposes: %i[open deposit withdraw repeat])
    account = mod.const_get(:Account)
    moved = mod.const_get(:Moved)
    second = taking(1)
    mod.const_set(:Repeat, Class.new(Pinky::Operation) {
      changes account
      emits moved
      input { field :times, Integer, min: 0 }
      requires("at most a trillion times", refusal: :too_many, next: "Ask for less.") { |_a, i| i.times <= 1_000_000_000_000 }
      define_method(:decide) do |_account, input|
        done = 0
        (done += 1) && second.call until done == input.times
        [moved.new(amount: 0)]
      end
    })

    assert(levels(mod).vacuous.any? { |v| v.what == :never_refuses && v.subject.sentence == "at most a trillion times" })
  end

  # The same, for a loop that asks nothing of an unknown value: only the time it takes can stop it.
  def test_a_guard_that_keeps_out_an_endless_loop_doesnt_hang_the_proof
    mod = bank(exposes: %i[open deposit withdraw spread])
    account = mod.const_get(:Account)
    moved = mod.const_get(:Moved)
    second = taking(1)
    mod.const_set(:Spread, Class.new(Pinky::Operation) {
      changes account
      emits moved
      input { field :size, Integer, min: 0 }
      requires("the size is at most 1000", refusal: :too_big, next: "Ask for less.") { |_a, i| i.size <= 1000 }
      define_method(:decide) do |_account, input|
        rate = input.size > 1000 ? 0 : 5
        left = 10
        (left -= rate) && second.call while left > 0
        [moved.new(amount: 0)]
      end
    })

    assert(levels(mod).vacuous.any? { |v| v.what == :never_refuses && v.subject.sentence == "the size is at most 1000" })
  end

  # An error from another thread that lands in a hook on :raise ends Ruby with "exception reentered (fatal)", and a walk has
  # one on (#220). The walk now runs in a child process, which is ended at its deadline, so no error is sent at all. In a
  # process of its own, since nothing could rescue that.
  def test_code_that_is_in_a_hook_when_its_time_runs_out_doesnt_crash_ruby
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-I", __dir__, "-e", IN_A_HOOK)

    assert status.success?, err
    assert_equal "never_refuses, 0 hooks on\n", out
  end

  IN_A_HOOK = <<~'RUBY'
    require "pinky/internal/proof"
    require "support/levels"
    require "support/moved_clock"
    include LevelsHelp
    time = MovedClock.new
    mod = bank(exposes: %i[open deposit withdraw spread])
    account = mod.const_get(:Account)
    moved = mod.const_get(:Moved)
    mod.const_set(:Spread, Class.new(Pinky::Operation) {
      changes account
      emits moved
      input { field :size, Integer, min: 0 }
      requires("the size is at most 1000", refusal: :too_big, next: "Ask for less.") { |_a, i| i.size <= 1000 }
      define_method(:decide) do |_account, input|
        time.move(OnAMovedClock::DAY) if input.size > 1000
        while input.size > 1000
          begin
            raise ArgumentError
          rescue ArgumentError
            nil
          end
        end
        [moved.new(amount: 0)]
      end
    })
    found = Pinky::Internal::Clock.use(time) { levels(mod).vacuous.map(&:what) }
    hooks = ObjectSpace.each_object(TracePoint).count(&:enabled?)
    puts "#{found.uniq.join(" ")}, #{hooks} hooks on"
  RUBY

  # What makes a walk's levels unsteady, found in a child process, is told to the parent (#398): another run may get further.
  # Here a walk is unsteady only in a child, where only Pinky's tries without a guard go.
  def test_an_unsteady_walk_in_a_child_process_is_told
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-I", __dir__, "-e", UNSTEADY)

    assert status.success?, err
    assert_equal "\"the prover stopped following the code at a child: only there\"\n", out
  end

  UNSTEADY = <<~'RUBY'
    require "pinky/internal/proof"
    require "support/levels"
    include LevelsHelp
    prover = Pinky::Internal::Prover
    parent = Process.pid
    only_there = prover::NoTranslation.new(reason: "only there", location: "a child", unsteady: true)
    prover::Solver.prepend(Module.new { define_method(:paths) { |*a, **k, &c| super(*a, **k, &c).tap { @unsteady ||= only_there unless Process.pid == parent } } })
    mod = bank(exposes: %i[open deposit withdraw spread])
    account = mod.const_get(:Account)
    moved = mod.const_get(:Moved)
    mod.const_set(:Spread, Class.new(Pinky::Operation) {
      changes account
      emits moved
      input { field :size, Integer, min: 0 }
      requires("the size is at most 1000", refusal: :too_big, next: "Ask for less.") { |_a, i| i.size <= 1000 }
      define_method(:decide) { |_account, _input| [moved.new(amount: 0)] }
    })
    puts levels(mod).unsteady&.reason.inspect
  RUBY

  # A rule that took too long to try says so, and doesn't claim that no state breaks it: a faster machine may find one.
  def test_a_rule_whose_samples_ran_out_of_time_says_so
    reason = with_guard_seconds(0.2) do
      tried = taking(0.05)
      levels(notes { |n| tried.call.then { n.revision.to_s != "-100000" } }).rules.first.reason
    end

    assert_match(/\ANot proved: .* ran past the 0\.2 seconds .* the level may differ\.\nNext: make the rule quicker/, reason)
    refute_match(/found no state/, reason)
  end

  # An app's rescue can catch the Interrupt that stops a sample, and then answer false. What a rule says after the
  # time ran out shows nothing, or a busy machine would raise a level.
  def test_a_rule_that_rescues_the_timeout_is_not_proved_by_what_it_says_then
    { Interrupt => nil, Exception => nil }.each_key do |rescued|
      stalled = late
      slow = proc do |n|
        stalled.call if n.revision.to_s != "1"
        true
      rescue rescued
        false
      end
      rule = with_guard_seconds(0.2) { levels(notes(&slow)).rules.first }

      assert_equal [:searched, false], [rule.level, rule.pass?], rescued.name
      assert_match(/ran past the 0\.2 seconds/, rule.reason)
      quick = proc do |n|
        n.revision.to_s != "0"
      rescue rescued
        false
      end
      assert_equal :proved, levels(notes(&quick)).rules.first.level, rescued.name
    end
  end

  # However the rule gets to answer after its time ran out, the answer counts for nothing. Each of these holds in every
  # state that can be, and says false only once it was stopped.
  def test_a_rule_that_answers_after_the_timeout_in_any_other_way_is_not_proved
    stalled = late
    slow = ->(n) { stalled.call if n.revision.to_s != "1" }
    ensured = proc do |n|
      late = true
      begin
        slow.call(n)
        late = false
        true
      ensure
        next false if late
      end
    end
    retried = proc do |n|
      caught = false
      begin
        slow.call(n) unless caught
        !caught
      rescue Interrupt
        caught = true
        retry
      end
    end
    # Only where it waits: a rule that always starts a thread is never tried at all, since the prover refuses it (#202).
    threaded = proc do |n|
      Thread.new { slow.call(n) }.join if n.revision.to_s != "1"
      true
    rescue Interrupt
      false
    end

    { "ensure" => ensured, "retry" => retried, "a thread" => threaded }.each do |way, predicate|
      rule = with_guard_seconds(0.2) { levels(notes(&predicate)).rules.first }

      assert_equal [:searched, false], [rule.level, rule.pass?], way
    end
  end

  # Their twins, which a sample makes false in time.
  def test_a_rule_that_answers_in_time_through_ensure_retry_or_a_thread_is_proved
    ensured = proc do |n|
      answer = n.revision.to_s != "0"
    ensure
      answer
    end
    retried = proc do |n|
      n.revision.to_s != "0"
    rescue Interrupt
      retry
    end
    threaded = proc { |n| Thread.new { n.revision.to_s != "0" }.value }

    { "ensure" => ensured, "retry" => retried }.each do |way, predicate|
      assert_equal :proved, levels(notes(&predicate)).rules.first.level, way
    end
    # The prover can't follow a thread, so the step isn't proved, whatever the samples show.
    assert_equal :searched, levels(notes(&threaded)).rules.first.level
  end

  # A rule that rescues what stops it and tries again for ever (#175). Its sample runs in a child process, which is ended
  # with SIGKILL, so the check goes on. The prover stops at the thread before the loop: a walk has no time limit. Its twin
  # answers false for revision 0 instead. In a process of its own, so that a check that hangs fails the test.
  def test_a_rule_that_retries_an_endless_loop_when_stopped_doesnt_hang_the_check
    endless, twin = ["time.move(OnAMovedClock::DAY); loop { }", "next n.revision.to_s != '0'"].map do |code|
      script = format(RETRIED, code)
      Open3.popen2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-I", __dir__, "-e", script) do |input, output, running|
        input.close
        said = Thread.new { output.read }
        Process.kill(:KILL, running.pid) unless running.join(120)
        said.value
      end
    end

    assert_match(/\A\[:searched, false, "Not proved: .* ran past the 0\.2 seconds/, endless)
    assert_equal "[:proved, true, nil]\n", twin
  end

  RETRIED = <<~'RUBY'
    require "pinky/internal/proof"
    require "support/levels"
    require "support/moved_clock"
    include LevelsHelp
    vacuity = Pinky::Internal::Proof::Vacuity
    vacuity.send(:remove_const, :GUARD_SECONDS)
    vacuity.const_set(:GUARD_SECONDS, 0.2)
    time = MovedClock.new
    Pinky::Internal::Clock.use(time) { rule = levels(notes do |n|
      if n.revision.to_s != "1"
        Thread.new { }.join
        %s
      end
      true
    rescue Interrupt
      retry
    end).rules.first
    p [rule.level, rule.pass?, rule.reason] }
  RUBY

  # A time limit of the caller's own around the check (#202). It lands in the parent, while a sample waits in its child
  # process, so the rule never sees it, and the caller gets its error. Without it, the rule reads searched: it is true in
  # every state, and says false only when it is stopped.
  # Here the caller's limit is a thread that raises once a sample has started to wait: it moved the clock by a second.
  def test_a_time_limit_around_the_check_raises_for_the_caller_and_proves_no_rule
    some = Class.new(StandardError)
    time = @time
    rule = lambda do |waits|
      proc do |n|
        n.revision.to_s == "1" || Thread.new { time.move(1) && (waits ? sleep : 1) }.value || true
      rescue Exception # rubocop:disable Lint/RescueException
        false
      end
    end

    [Timeout::Error, some].each do |error|
      checking = Thread.current
      caller_limit = Thread.new do
        from = time.now
        Kernel.sleep(MovedClock::LOOK) until time.now > from
        checking.raise(error)
      end
      assert_raises(error) { levels(notes(&rule.call(true))) }
      caller_limit.join
    end
    assert_equal [:searched, false], levels(notes(&rule.call(false))).rules.first.then { |found| [found.level, found.pass?] }
  end

  # Rules that keep what they answer between calls (#194). Each holds in every state that can be. Stopped in the middle, it
  # would keep a wrong answer for revision 0, and a later try would read it. A stopped try runs in a child process of its
  # own, so what it kept stays there. Each twin keeps a right answer, in time, that is false for revision 0.
  def test_a_rule_that_keeps_its_answers_is_not_proved_by_one_kept_from_a_stopped_try
    stalled = late
    validator = lambda do |stopped|
      cache = {}
      valid = lambda do |key|
        stalled.call if stopped && key == "0"
        stopped || key != "0"
      rescue Exception # rubocop:disable Lint/RescueException
        false
      end
      proc { |n| cache.fetch(n.revision.to_s) { |key| cache[key] = valid.call(key) } }
    end
    table = lambda do |stopped|
      rows = {}
      build = lambda do
        return unless rows.empty?

        rows["-1"] = "-1"
        stalled.call if stopped
        rows["0"] = stopped ? "0" : "zero"
      end
      proc { |n| %w[0 -1].include?(n.revision.to_s) ? build.call.then { rows[n.revision.to_s] == n.revision.to_s } : true }
    end

    { "a memoized validator that rescues Exception" => validator, "a table filled one row at a time" => table }.each do |way, rule|
      kept, twin = [true, false].map { |stopped| levels(notes(&rule.call(stopped))).rules.first }

      assert_equal [:searched, false], [kept.level, kept.pass?], way
      assert_equal [:proved, true], [twin.level, twin.pass?], "#{way}, twin"
    end
  end

  # The same, when a guard that was stopped while Pinky asked whether it can refuse writes the cache that a rule reads.
  def test_a_rule_is_not_proved_by_what_a_stopped_guard_left_in_a_cache
    kept, twin = [[1, true], [0, false]].map do |seconds, answer|
      cache = {}
      reader = notes { |n| cache.fetch(n.revision.to_s, true) }
      found = with_guard_seconds(0.3) { Pinky::Internal::Proof.run(guard_writing(cache, seconds, answer), reader).levels }
      found.rules.find { |rule| rule.on == reader.const_get(:Note) }
    end

    assert_equal [:searched, false], [kept.level, kept.pass?]
    assert_equal [:proved, true], [twin.level, twin.pass?], "twin"
  end

  # As rarely_refusing, with a guard that says in `cache` whether it ended, after `seconds`, and then what it answers. One that
  # takes any time at all waits until it is stopped.
  def guard_writing(cache, seconds, answer)
    slow = late(seconds)
    Module.new do
      extend Pinky::BoundedContext
      exposes :write
      written = const_set(:Written, Class.new(Pinky::Event) { field :times, Integer })
      note = const_set(:Note, Class.new(Pinky::Aggregate) {
        field :times, Integer
        evolve { creates(written) { |event| new(times: event.times) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) {
        creates note
        emits written
        input { field :times, Integer }
        requires("not that many times", refusal: :too_many, next: "Ask for less.") do |input|
          next true unless input.times == 123_456

          done = false
          begin
            slow.call if seconds.positive?
            done = answer
          ensure
            cache["0"] = done
          end
          false
        end
        ensures("the times are not that many", refusal: :too_many) { |made, _| made.times != 123_456 }
        define_method(:decide) { |input| [written.new(times: input.times)] }
      })
    end
  end

  # The same limit says whether a guard can refuse.
  def test_a_guard_is_not_shown_to_refuse_by_what_a_rule_says_after_the_time_ran_out
    { 0.6 => true, 0 => false }.each do |seconds, never_seen|
      found = with_guard_seconds(1) { levels(rarely_refusing(seconds)) }

      assert_equal never_seen, found.vacuous.any? { |v| v.what == :never_refuses }, "#{seconds} s"
    end
  end

  # A guard that only an input no search tries gets past, and a postcondition that takes this long to say no to it.
  def rarely_refusing(seconds)
    took = taking(seconds)
    Module.new do
      extend Pinky::BoundedContext
      exposes :write
      written = const_set(:Written, Class.new(Pinky::Event) { field :times, Integer })
      note = const_set(:Note, Class.new(Pinky::Aggregate) {
        field :times, Integer
        evolve { creates(written) { |event| new(times: event.times) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) {
        creates note
        emits written
        input { field :times, Integer }
        requires("not that many times", refusal: :too_many, next: "Ask for less.") { |input| input.times != 123_456 }
        ensures("the times are not that many", refusal: :too_many) do |made, _|
          next true unless made.times == 123_456

          took.call if seconds.positive?
          false
        rescue Interrupt
          false
        end
        define_method(:decide) { |input| [written.new(times: input.times)] }
      })
    end
  end

  def with_guard_seconds(seconds)
    vacuity = Pinky::Internal::Proof::Vacuity
    usual = vacuity.send(:remove_const, :GUARD_SECONDS)
    vacuity.const_set(:GUARD_SECONDS, seconds)
    yield
  ensure
    vacuity.send(:remove_const, :GUARD_SECONDS)
    vacuity.const_set(:GUARD_SECONDS, usual)
  end
end
