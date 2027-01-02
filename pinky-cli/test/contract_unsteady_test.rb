# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "support/contracts"

# No contract is written from a check that another run may not repeat: one that a clock or another thread disturbed (#218).
# In a file of its own: some tests check an app once for each walk or question of the prover, and each check looks through
# every app in the process.
class ContractUnsteadyTest < Minitest::Test
  include Contracts

  # A counter that starts at 1, and that each bump changes by `by`. Z3 is asked whether it stays above 0. `guard` is Bump's,
  # with the invariant's code, and `ensured` its postcondition.
  def self.counter(by:, level: {}, guard: nil, ensured: nil, ensured_level: { accept: :runtime, because: "it is only a trial" })
    Module.new do
      started = const_set(:Started, Class.new(Pinky::Event))
      bumped = const_set(:Bumped, Class.new(Pinky::Event))
      counter = const_set(:Counter, Class.new(Pinky::Aggregate) {
        field :count, Integer
        invariant("a counter is above 0", refusal: :too_low, **level) { |one| one.count > 0 }
        evolve do
          creates(started) { |_| new(count: 1) }
          on(bumped) { |one, _| one.with(count: one.count + by) }
        end
      })
      const_set(:Start, Class.new(Pinky::Operation) { creates counter; emits started; define_method(:decide) { |_input| [started.new] } })
      const_set(:Bump, Class.new(Pinky::Operation) {
        changes counter
        emits bumped
        requires("it may be bumped", refusal: :too_low, next: "Start another.", &guard) if guard
        ensures("the count changes", **ensured_level, &ensured) if ensured
        define_method(:decide) { |_counter, _input| [bumped.new] }
      })
      extend Pinky::BoundedContext
      exposes :start, :bump
    end
  end

  Counting = counter(by: 1)
  CountingThatSettles = counter(by: 1, level: { accept: :searched, because: "it is only a trial" })
  # No counter is below 0, so no call gets past the guard, and the postcondition holds of nothing.
  CountingThatNeverBumps = counter(by: -5, guard: proc { |one, _| one.count < 0 }, ensured: proc { |before, after, _| after.count < before.count })
  # The same, for the test that needs one that was never checked before.
  CountingThatIsNew = counter(by: -5, guard: proc { |one, _| one.count < 0 }, ensured: proc { |before, after, _| after.count < before.count })
  # The same, with a guard that isn't pure.
  CountingThatWaits = counter(by: -5, guard: proc { |one, _| Thread.pass; one.count < 0 }, ensured: proc { |before, after, _| after.count < before.count })
  # No run gets a counter above 5. The step is proved, and only a sample can show that the postcondition may be false.
  CountingThatIsNeverHigh = counter(by: -5, guard: proc { |one, _| one.count > 5 }, ensured_level: {},
                                    ensured: proc { |before, after, _| after.count == before.count - 5 || after.count.bit_length < 0 })

  # Z3's time runs out on the question of this number, for as long as the block runs, without waiting for it.
  def unanswered(number, count: -> {})
    solver = Internal::Prover::Solver
    usual = solver.instance_method(:answer_to)
    asked = 0
    solver.send(:remove_method, :answer_to)
    solver.define_method(:answer_to) do |*question|
      count.call
      raise Timeout::Error if (asked += 1) == number

      usual.bind_call(self, *question)
    end
    yield
  ensure
    solver.send(:remove_method, :answer_to)
    solver.define_method(:answer_to, usual)
    solver.send(:private, :answer_to)
  end

  # The check of `mod` once for each walk that the prover makes, with the block run at the start of that one.
  def on_each_walk(mod, &disturb)
    walks = 0
    on_walks(->(_watch) { walks += 1 }) { check(mod) }
    assert_operator walks, :>, 5
    found = (1..walks).map do |number|
      walk = 0
      on_walks(->(watch) { disturb.call(watch) if (walk += 1) == number }) { check(mod) }
    end
    found.each { |one| assert_raises(Contract::NotPassed) { Contract.write([one]) } if one.proof.levels.unsteady }
  end

  def on_walks(first)
    watch = Internal::Prover::Watch
    usual = watch.instance_method(:over)
    watch.send(:remove_method, :over)
    watch.define_method(:over) { |walk, &code| usual.bind_call(self, walk) { first.call(self); code.call } }
    yield
  ensure
    watch.send(:remove_method, :over)
    watch.define_method(:over, usual)
  end

  # Before any walk, since code that starts a thread is stopped on every run.
  # What it raises fails the test, which would else wait for it for ever.
  def another_thread
    @others = Thread.new do
      loop do
        # Nothing is cleared that wasn't called: the block may be set right after this looked.
        if @asked
          begin
            @asked.call
          ensure
            @asked = nil
          end
        end
        sleep 0.001
      end
    end
    @others.abort_on_exception = true
  end

  # Runs the block in that thread, and goes on once it is done. It waits without a call, since the prover sees each one.
  def meanwhile(&block)
    @asked = block
    nil while @asked
  end

  def teardown = @others&.kill&.join

  # The level of the postcondition, and why another run may give another.
  def outcome(check) = [check.proof.levels.rules.find { |rule| rule.sentence == "the count changes" }.level, check.proof.levels.unsteady&.reason]
  def refusal(check) = assert_raises(Contract::NotPassed) { Contract.write([check]) }.message

  UNSTEADY = "A level may be too low or too high, so no contract is written: "
  UNANSWERED = /\A#{UNSTEADY}Z3 took more than .+ seconds\.\nNext: run the check again when the machine is less busy\.\z/

  # #218: Z3's clock is the other one that a busy machine can run out.
  def test_a_check_in_which_z3_does_not_answer_in_time_gets_no_contract
    Dir.mktmpdir do |folder|
      silent = "#{folder}/z3"
      File.write(silent, "#!/bin/sh\nexec sleep 60\n", perm: 0o755)
      late = check(CountingThatSettles, solver: { command: silent, timeout: 0.1 })
      assert_equal "Z3 took more than 0.1 seconds", late.proof.levels.unsteady.reason
      assert_match(UNANSWERED, assert_raises(Contract::NotPassed) { Contract.write([late]) }.message)

      # A rule that doesn't pass comes first, and isn't told to accept a level that gives no contract.
      failed = assert_raises(Contract::NotPassed) { contract(Counting, solver: { command: silent, timeout: 0.1 }) }.message
      assert_match(/doesn't pass.*Z3 took more than 0\.1 seconds.*\nNext: run the check again when the machine is less busy\.\z/m, failed)
    end
    assert_nil check(CountingThatSettles).proof.levels.unsteady
    assert_equal "proved", contract(CountingThatSettles).rules.first.level
  end

  # Z3 counts its own work, so it stops at the same question on every machine.
  def test_a_check_in_which_z3_reaches_its_limit_of_work_gets_a_contract
    stopped = check(CountingThatSettles, solver: { max_work: 1 })

    assert_match(/Z3 reached its limit of 1 units of work/, stopped.proof.levels.rules.first.reason)
    assert_equal "searched", Contract.write([stopped]).values.first.rules.first.level
  end

  # Whichever question it is. One of them would have shown that no call gets past the guard, so without its answer the
  # rule reads as proved, which is more than it is.
  def test_a_level_that_an_unanswered_question_raises_gets_no_contract
    level = ->(check) { check.proof.levels.rules.find { |rule| rule.sentence == "the count changes" }.level }
    asked = 0
    whole = unanswered(nil, count: -> { asked += 1 }) { check(CountingThatNeverBumps) }
    assert_equal :runtime, level[whole]
    assert_equal "runtime", Contract.write([whole]).values.first.rules.find { |rule| rule.on == "Bump" }.level

    late = (1..asked).map { |number| unanswered(number) { check(CountingThatNeverBumps) } }
    late.each { |one| assert_raises(Contract::NotPassed) { Contract.write([one]) } }
    raised = late.find { |one| level[one] == :proved }
    assert raised, "no unanswered question raised the level"
    assert raised.proof.levels.pass?
    assert_match(UNANSWERED, assert_raises(Contract::NotPassed) { Contract.write([raised]) }.message)
  end

  # The prover stops code that waits for more than 5 seconds. Here one walk at a time is late, however fast the machine is.
  def test_a_check_in_which_a_walk_waits_too_long_gets_no_contract
    late = ->(watch) { watch.instance_variable_set(:@deadline, 0.0) }
    assert_equal [:runtime, nil], outcome(check(CountingThatWaits))
    found = on_each_walk(CountingThatWaits, &late)

    raised = found.find { |one| outcome(one).first == :proved }
    assert raised, "no late walk raised the level"
    assert raised.proof.levels.pass?
    assert_match(/\A#{UNSTEADY}the prover stopped following the code at .+contract_unsteady_test\.rb:\d+: it waited for more than 5 seconds.*\nNext: take it out: .+ are pure\.\z/, refusal(raised))
    # Its twin never waits, so no clock is looked at.
    on_each_walk(CountingThatNeverBumps, &late).each { |one| assert_equal [:runtime, nil], outcome(one) }
  end

  # The rules are pure, and a thread of the app does something at the same time.
  def test_a_check_in_which_another_thread_ends_a_walk_gets_no_contract
    another_thread
    known = { 7 => 1 }.compare_by_identity
    found = on_each_walk(CountingThatNeverBumps) { meanwhile { known.key?(7) } }

    raised = found.find { |one| outcome(one).first == :proved }
    assert raised, "no walk that ended raised the level"
    assert_match(/\A#{UNSTEADY}the prover stopped following the code at .+: while the code runs, another thread .* by identity\.\nNext: don't run that thread during the check/, refusal(raised))
    on_each_walk(CountingThatNeverBumps) { meanwhile { { 7 => 1 }.key?(7) } }.each { |one| assert_equal [:runtime, nil], outcome(one) }
  end

  # The thread uses a value of an earlier walk, which had stopped for a reason of its own that is the same on every run.
  # What it does to this walk is chance all the same.
  def test_a_check_in_which_another_thread_uses_a_value_of_an_earlier_walk_gets_no_contract
    another_thread
    old = nil
    stopped = Internal::Prover::Exploration.paths(:old) { |value| (old = value).bit_length }
    assert_equal [false], stopped.map { |path| path.outcome.unsteady }
    found = on_each_walk(CountingThatNeverBumps) { meanwhile { old > 0 rescue nil } }

    raised = found.find { |one| outcome(one).first == :proved }
    assert raised, "no walk that ended raised the level"
    assert_match(/\A#{UNSTEADY}the prover stopped following the code at .+bit_length/, refusal(raised))
  end

  # Else the contract of a check that nothing disturbed would have a wrong level, and nothing would say so.
  def test_a_disturbed_check_leaves_nothing_behind_for_the_next_one
    another_thread
    known = { 7 => 1 }.compare_by_identity
    disturbed = on_walks(->(_watch) { meanwhile { known.key?(7) } }) { check(CountingThatIsNew) }
    refute_nil disturbed.proof.levels.unsteady
    assert_raises(Contract::NotPassed) { Contract.write([disturbed]) }

    after = check(CountingThatIsNew)
    assert_equal [:runtime, nil], outcome(after)
    levels = Contract.write([after]).values.first.rules.map { |rule| [rule.on, rule.level] }
    assert_equal [%w[Bump runtime], %w[Counter proved]], levels
  end

  # Accepting a lower level would only lead to the other refusal.
  def test_a_rule_that_fails_by_chance_is_not_told_to_accept_a_lower_level
    late = with_guard_seconds(0) { check(CountingThatIsNeverHigh) }
    assert_match(/doesn't pass.*No run of the search accepted .*Bump.*\nNext: change the code so that the rule reaches its level\.\z/m, refusal(late))

    # The same rule with a reason that no clock gave.
    guarantee = late.proof.levels.rules.map { |rule| rule.with(out_of_time: false) }
    steady = late.with(proof: late.proof.with(levels: late.proof.levels.with(rules: guarantee)))
    assert_match(/, or accept a lower one beside the rule\.\z/, refusal(steady))
  end
end
