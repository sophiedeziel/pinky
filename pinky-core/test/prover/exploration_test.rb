# frozen_string_literal: true

require "open3"
require "minitest/autorun"
require "monitor"
require "timeout"
require "pinky"
require "pinky/internal/prover"

class ExplorationTest < Minitest::Test
  include Pinky::Internal::Prover

  class Sailing < Pinky::Internal::Value
    field :capacity, Integer
    field :aboard, Integer
  end

  def test_every_path_is_followed_with_its_conditions
    paths = Exploration.paths(:rides) do |rides|
      if rides < 1 then :none
      elsif rides < 10 then :some
      else :many
      end
    end

    assert_equal(
      { none: ["(< |unknown rides| 1)"],
        some: ["(not (< |unknown rides| 1))", "(< |unknown rides| 10)"],
        many: ["(not (< |unknown rides| 1))", "(not (< |unknown rides| 10))"] },
      paths.to_h { |path| [path.outcome.value, path.conditions.map(&:to_smt)] }
    )
  end

  def test_code_that_asks_nothing_has_one_path
    path, *others = Exploration.paths(:a, :b) { |a, b| a + b }

    assert_empty others
    assert_empty path.conditions
    assert_equal %i[a b], path.unknowns
    assert_equal "(+ |unknown a| |unknown b|)", StandIn.instance_method(:pinky_term).bind_call(path.outcome.value).to_smt
  end

  def test_the_same_question_is_asked_once
    assert_equal 2, Exploration.paths(:a) { |a| [a < 1, a < 1, a >= 1] }.size
  end

  # RFC 0007's ferry, on the values that apps declare: the rule holds after boarding, unless the guard forgets who is
  # already aboard.
  def test_a_rule_is_proved_or_broken_on_plain_ruby
    assert_nil overloaded { |sailing, passengers| passengers <= sailing.capacity - sailing.aboard }

    broken = overloaded { |sailing, passengers| passengers <= sailing.capacity }
    assert_operator broken[:aboard] + broken[:passengers], :>, broken[:capacity]
    assert_operator broken[:passengers], :<=, broken[:capacity]
  end

  def test_an_error_is_an_outcome
    zero, *others = Exploration.paths(:a) { |a| 10 / a }.map(&:outcome).sort_by { |outcome| outcome.is_a?(Raised) ? 0 : 1 }

    assert_instance_of ZeroDivisionError, zero.error
    assert(others.all?(Returned))
  end

  def test_only_the_path_without_a_translation_is_stopped
    outcomes = Exploration.paths(:a) { |a| a < 0 ? a**2 : a }.map(&:outcome)

    assert_equal [NoTranslation, Returned], outcomes.map(&:class)
    assert_equal "Integer#** isn't translated yet", outcomes.first.reason
    assert_match(/exploration_test\.rb:\d+\z/, outcomes.first.location)
  end

  def test_the_code_cannot_hide_that_it_has_no_translation
    assert_no_translation { |a| a**2 rescue 0 }
    assert_no_translation do |a|
      a**2
    rescue Exception
      0
    end
    assert_no_translation do |a|
      a**2
    ensure
      next 0
    end
  end

  # Ruby raises a TypeError here only because the value isn't really an Integer.
  def test_the_code_cannot_hide_a_type_error
    assert_no_translation { |a| 10.gcd(a) rescue 0 }
  end

  def test_a_type_error_that_the_code_raises_is_its_own_error
    [
      ->(_) { raise TypeError, "nozzle must be set" },
      ->(_) { fail TypeError.new("nozzle must be set") },
      ->(_) { [1].each { raise TypeError, "nozzle must be set", caller } }
    ].each do |code|
      outcome = Exploration.paths(:a, &code).first.outcome
      assert_instance_of Raised, outcome
      assert_equal "nozzle must be set", outcome.error.message
    end
    assert_equal [Returned.new(1)], Exploration.paths(:a) { raise TypeError rescue 1 }.map(&:outcome)
  end

  def test_a_type_error_of_ruby_next_to_one_of_the_code_is_still_noticed
    assert_no_translation { |a| (raise TypeError rescue 10.gcd(a)) rescue 0 }
    assert_no_translation { |a| raise TypeError, 10.gcd(a).to_s rescue 0 }
    failing = Class.new(StandardError) { def initialize(value) = super(10.gcd(value)) }
    assert_no_translation { |a| raise failing, a rescue 0 }
    failing = Class.new(StandardError) { def initialize(_) = super(Integer(nil)) }
    assert_no_translation { |a| raise failing, a rescue 0 }
  end

  # Found in the review of #44: this was proved to be 1 for every value, and it is 5 for 5.
  def test_code_that_starts_a_thread_has_no_translation
    outcome = Exploration.paths(:a) { |a| Thread.new { 5.gcd(a) rescue 1 }.value }.first.outcome
    assert_equal "it starts a thread or a process", outcome.reason

    assert_no_translation { |a| Thread.start { 5.gcd(a) rescue 1 }.value }
    assert_no_translation { |a| Thread.fork { 5.gcd(a) rescue 1 }.value }
    assert_no_translation { |a| Class.new(Thread).new { 5.gcd(a) rescue 1 }.value }
    assert_no_translation do |a|
      Thread.new { 5.gcd(a) }.value
    rescue Exception
      1
    end
  end

  def test_code_that_starts_a_process_or_a_ractor_has_no_translation
    assert_no_translation { fork { exit! } }
    assert_no_translation { Process.fork { exit! } }
    assert_no_translation { Kernel.fork { exit! } }
    assert_no_translation { Process._fork }
    assert_no_translation { exit!(0) }
    assert_no_translation { |a| Ractor.new(a) { |b| 5.gcd(b) rescue 1 } }
  end

  # In a process of its own, as a check walks: Process.daemon once went through, and the walk went on in the background (#319).
  # IO.popen("-") forks too, and stops the walk before that, as any IO.popen does (#416).
  def test_code_that_goes_on_in_another_process_has_no_translation
    script = <<~RUBY
      require "pinky/internal/proof"
      include Pinky::Internal
      $stdout.sync = true
      started = Process.pid
      [-> { Process.daemon(true, true) }, -> { Process.daemon }, -> { IO.popen("-") { nil } }, -> { Process.pid }].each do |call|
        outcome = Proof::Ending.refused { Proof::Ending.watched { Prover::Exploration.paths(:a) { call.call }.first.outcome } }
        puts outcome.respond_to?(:reason) ? outcome.reason : outcome.class.name[/\\w+$/]
      end
      puts Process.pid == started
    RUBY
    output, = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", script)

    assert_equal [*["it starts a thread or a process"] * 2, "it starts another program, whose answer comes from outside the app", "Returned", "true"],
                 output.lines(chomp: true)
  end

  def test_a_type_error_in_a_thread_that_was_already_running_is_noticed
    questions = Queue.new
    answers = Queue.new
    worker = Thread.new { answers << (5.gcd(questions.pop) rescue 1) }

    assert_no_translation { |a| questions << a; answers.pop }
  ensure
    worker.kill
  end

  # The code and the thread share a variable, and nothing says that a value was handed over.
  def test_what_answers_without_asking_is_noticed_in_every_thread
    table = { 7 => true }.compare_by_identity
    {
      ->(a) { table.key?(a) } => "it looks something up by identity",
      ->(a) { (a..7).size } => "it asks for the size of a range",
      ->(a) { ObjectSpace::WeakMap.new.key?(a) } => "it looks something up by identity",
      ->(a) { Set[7].compare_by_identity.include?(a) } => "it looks something up by identity",
      ->(a) { catch(7) { throw a } rescue false } => "it uses throw"
    }.each do |lookup, reason|
      asked = answered = nil
      worker = Thread.new do
        loop do
          next Thread.pass unless asked

          value, = asked
          asked = nil
          answered = [(lookup.call(value) rescue false)]
        end
      end
      outcomes = Exploration.paths(:a) do |a|
        answered = nil
        asked = [a]
        Thread.pass until answered
        answered.first
      end.map(&:outcome)
      worker.kill

      assert_equal [NoTranslation], outcomes.map(&:class).uniq
      assert_includes outcomes.first.reason, "another thread does what it can't be trusted with: #{reason}"
    end
  end

  # From the review of the fix: the walk had failed, the worker's next question ended it, and the code waited for ever.
  def test_a_worker_that_ends_the_walk_goes_on_and_the_code_does_not_wait
    table = { 7 => true }.compare_by_identity
    [->(a) { table.key?(a) || a == 13 }, ->(a) { table.key?(a); a.bit_length < 3 }, ->(a) { a.bit_length < 3 }].each do |lookup|
      asked = answered = nil
      worker = Thread.new do
        loop do
          next Thread.pass unless asked

          value, = asked
          asked = nil
          answered = [(lookup.call(value) rescue false)]
        end
      end
      polling = lambda do |a|
        answered = nil
        asked = [a]
        Thread.pass until answered
        answered.first
      end

      Timeout.timeout(20) { assert_no_translation(&polling) }
      assert_predicate worker, :alive?
      assert_equal false, polling.call(100)
    ensure
      worker&.kill
    end
  end

  # The worker doesn't rescue the first check's stop, and each later one would wait for it for ever.
  def test_a_later_check_does_not_wait_for_a_thread_that_an_earlier_one_ended
    asked = answered = nil
    worker = Thread.new do
      loop do
        next Thread.pass unless asked

        value, = asked
        asked = nil
        answered = [value.bit_length]
      end
    end
    worker.report_on_exception = false
    code = lambda do |a|
      answered = nil
      asked = [a]
      Thread.pass until answered
      answered.first
    end

    Timeout.timeout(30) { 2.times { assert_no_translation(&code) } }
    refute_predicate worker, :alive?
    assert_equal [Returned, Returned], Exploration.paths(:a) { |a| a < 1 }.map { |path| path.outcome.class }
  ensure
    worker&.kill
  end

  # The code rescued its own stop, and then waits for a worker that the prover's next stop ended.
  def test_code_that_goes_on_after_its_own_stop_does_not_wait_for_a_thread_that_ended
    asked = nil
    worker = Thread.new { Thread.pass until asked; asked.first.bit_length }
    worker.report_on_exception = false

    Timeout.timeout(20) do
      assert_no_translation do |a|
        begin
          a.bit_length
        rescue Exception
          nil
        end
        asked = [a]
        Thread.pass while true
      end
    end
  ensure
    worker&.kill
  end

  # Pinky's own code makes the call here, and it is still the app's comparison.
  def test_a_rule_made_of_a_bound_method_is_noticed_in_another_thread
    compare = BasicObject.instance_method(:equal?).method(:bind_call).to_proc
    rule = Pinky::Internal::Rule.new(sentence: "the same", condition: compare)
    asked = answered = nil
    worker = Thread.new do
      loop do
        next Thread.pass unless asked

        value, = asked
        asked = nil
        answered = [rule.holds?(value, 7)]
      end
    end

    assert_no_translation do |a|
      answered = nil
      asked = [a]
      Thread.pass until answered
      answered.first
    end
  ensure
    worker&.kill
  end

  # The walk fails while the code holds a lock, and the check must not leave it held.
  def test_code_whose_walk_was_ended_by_another_thread_still_cleans_up
    table = { 7 => true }.compare_by_identity
    lock = Mutex.new
    monitor = Monitor.new
    asked = answered = nil
    worker = Thread.new do
      loop do
        next Thread.pass unless asked

        value, = asked
        asked = nil
        table.key?(value)
        answered = true
      end
    end

    assert_no_translation do |a|
      answered = nil
      lock.lock
      monitor.enter
      asked = [a]
      nil until answered
    ensure
      monitor.exit
      lock.unlock
    end
    refute_predicate lock, :locked?
    refute_predicate monitor, :mon_locked?
  ensure
    worker&.kill
  end

  def test_a_cleanup_that_waits_is_not_cut
    lock = Mutex.new

    assert_no_translation do |a|
      lock.lock
      a.gcd(2)
    ensure
      sleep(0.001)
      Thread.pass
      2_000.times { Thread.pass }
      lock.unlock
    end
    refute_predicate lock, :locked?
  end

  # Ruby's TypeError is noted, and the code goes on. No other thread is involved, so nothing interrupts it.
  def test_code_that_rescues_a_type_error_still_waits_as_it_likes
    done = false

    assert_no_translation do |a|
      10.gcd(a) rescue 0
      sleep(0.001)
      done = true
    end
    assert done
  end

  # Pinky's own `dig` is what calls the lookup, and it is still the app's lookup.
  def test_a_dig_in_another_thread_is_noticed
    table = { 7 => true }.compare_by_identity
    asked = answered = nil
    worker = Thread.new do
      loop do
        next Thread.pass unless asked

        value, = asked
        asked = nil
        answered = [table.dig(value)]
      end
    end

    assert_no_translation do |a|
      answered = nil
      asked = [a]
      Thread.pass until answered
      answered.first
    end
  ensure
    worker&.kill
  end

  # A walk in another thread kept its value, and this code uses it and rescues the error.
  def test_a_value_that_another_thread_kept_ends_the_walk_that_uses_it
    kept = nil
    Thread.new { Exploration.paths(:b) { |b| kept = b } }.join

    assert_no_translation { (kept < 1) rescue false }
  end

  # Ruby shows nothing of what a hook does, so a lookup in one was proved.
  def test_a_hook_that_the_code_turns_on_ends_the_walk
    table = { 7 => true }.compare_by_identity
    made = TracePoint.new(:c_call) { nil }

    assert_no_translation do |a|
      found = nil
      TracePoint.new(:c_call) { found ||= [table.key?(a)] }.enable { "a".upcase }
      found.first
    end
    assert_no_translation { made.enable { "a".upcase } }
    assert_no_translation { set_trace_func(nil) }
    assert_no_translation { Thread.current.set_trace_func(nil) }
  end

  def self.watched(value) = value

  def test_nothing_is_proved_while_a_hook_of_the_app_is_on
    everywhere = TracePoint.new(:end) { nil }
    one_method = TracePoint.new(:call) { nil }

    everywhere.enable { assert_hooked }
    one_method.enable(target: self.class.method(:watched)) { assert_hooked }
    begin
      set_trace_func(proc { nil })
      assert_hooked
    ensure
      set_trace_func(nil)
    end
    assert_equal [Returned, Returned], Exploration.paths(:a) { |a| a < 1 }.map { |path| path.outcome.class }
  end

  # SimpleCov's setup. In a process of its own, since Coverage is one for the whole program.
  def test_coverage_does_not_stop_a_proof
    script = <<~RUBY
      require "coverage"
      Coverage.start(lines: true, branches: true, methods: true)
      require "pinky/internal/prover"
      include Pinky::Internal::Prover
      ask = -> { Exploration.paths(:a) { |a| a < 1 }.map { |path| path.outcome.class.name[/\\w+$/] } }
      puts 4.times.map { Thread.new { ask.call } }.flat_map(&:value).tally
      TracePoint.new(:end) { nil }.enable { puts ask.call }
      puts Coverage.running?
    RUBY
    output, = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", script)

    assert_equal [{ "Returned" => 8 }.to_s, "NoTranslation", "true"], output.lines(chomp: true)
  end

  # The code worked for longer than a walk may wait, and its cleanup waits too.
  def test_a_cleanup_after_slow_code_is_not_cut
    lock = Mutex.new

    assert_no_translation do |a|
      lock.lock
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      nil while Process.clock_gettime(Process::CLOCK_MONOTONIC) - start < 5.2
      a.gcd(2)
    ensure
      sleep(0.001)
      lock.unlock
    end
    refute_predicate lock, :locked?
  end

  def test_two_checks_at_once_do_not_disturb_each_other
    lost = ->(a) { a.bit_length < 3 }
    clean = ->(a) { sleep(0.002); a < 1 }
    beside = Thread.new { loop { Exploration.paths(:b, &lost) } }

    10.times { assert_equal [Returned, Returned], Exploration.paths(:a, &clean).map { |path| path.outcome.class } }
  ensure
    beside&.kill
  end

  # A loop that calls nothing, and that rescues Interrupt, is stopped by the walk's clock (#175). The other path is still
  # followed, and code that ends isn't stopped. In a process of its own, which is ended if the walk never is: nothing else
  # ends it, since a walk holds off every interrupt.
  def test_a_walk_that_never_ends_is_stopped_and_the_others_go_on
    script = <<~'RUBY'
      require "pinky/internal/prover"
      include Pinky::Internal::Prover
      paths = Exploration.paths(:a) do |a|
        begin
          nil while a > 0
        rescue Interrupt
          retry
        end
        :ended
      end
      paths.each { |path| p(path.outcome.is_a?(NoTranslation) ? path.outcome.to_h.slice(:reason, :location, :unsteady) : path.outcome) }
    RUBY
    output = Open3.popen2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../../lib", __dir__), "-e", script) do |input, out, running|
      input.close
      text = Thread.new { out.read }
      Process.kill(:KILL, running.pid) unless running.join(60)
      text.value
    end
    stopped, ended = output.lines(chomp: true).partition { |line| line.start_with?("{") }

    assert_equal 1, stopped.size, output
    assert_match(/\A\{reason: "it ran for more than 10 seconds, maybe only for an unknown value", location: "-e:5", unsteady: false\}\z/, stopped.first.gsub(/:(\w+)=>/, '\1: '))
    assert_equal ["#<data Pinky::Internal::Prover::Returned value=:ended>"], ended
  end

  # The worker is gone, and the code would wait for ever.
  def test_code_that_waits_for_a_thread_that_ended_is_stopped
    asked = nil
    Thread.report_on_exception = false
    worker = Thread.new { Thread.pass until asked; asked.first.bit_length }

    Timeout.timeout(20) { assert_no_translation { |a| asked = [a]; Thread.pass until false } }
  ensure
    Thread.report_on_exception = true
    worker&.kill
  end

  def test_waiting_for_another_thread_has_no_translation
    queue = Queue.new([1])
    done = Thread.new { 1 }.tap(&:join)

    assert_no_translation { queue.pop }
    assert_no_translation { |a| queue << a }
    assert_no_translation { |a| SizedQueue.new(1).push(a) }
    assert_no_translation { ConditionVariable.new.signal }
    assert_no_translation { done.value }
  end

  # A test runner's thread, or a server's, that does what every thread may do.
  def test_a_thread_beside_the_check_changes_nothing
    turns = 0
    beside = Thread.new do
      queue = Queue.new
      loop do
        queue << { 1 => 2 }[1]
        queue.pop
        Mutex.new.synchronize { Thread.new { turns += 1 }.join }
        Timeout.timeout(5) { [3, 1].sort }
      end
    end
    outcomes = Exploration.paths(:a) do |a|
      before = turns
      Thread.pass until turns > before + 2
      a < 1
    end.map(&:outcome)

    assert_equal [Returned, Returned], outcomes.map(&:class)
  ensure
    beside.kill
  end

  def test_what_would_need_a_guess_has_no_translation
    assert_no_translation { |a| "#{a} rides" }
    assert_no_translation { |a| { 1 => :one }[a] }
    assert_no_translation { |a| [1, 2][a] }
    assert_no_translation { |a| a < 1.5 }
    assert_no_translation { |a| 1.equal?(a) }
    assert_no_translation(&:unheard_of)
  end

  def test_a_loop_without_an_end_is_reported
    outcomes = Exploration.paths(:a, max_questions: 5) { |a| a -= 1 while a > 0 }.map(&:outcome)

    assert_equal 5, outcomes.grep(Returned).size
    assert_equal ["it branches more than 5 times on unknown values"], outcomes.grep(NoTranslation).map(&:reason)
  end

  # The values of a path that isn't followed are still in the list, so nothing can be taken for proved.
  def test_too_many_paths_are_reported_and_none_is_dropped
    code = proc { |a, b, c| [a, b, c].count(&:positive?) }
    paths = Exploration.paths(:a, :b, :c, max_paths: 3, &code)

    assert_equal 3, paths.map(&:outcome).grep(Returned).size
    assert_equal ["it has more than 3 paths"], paths.map(&:outcome).grep(NoTranslation).map(&:reason).uniq
    Solver.open do |solver|
      [-1, 1].repeated_permutation(3) do |values|
        known = %i[a b c].zip(values).map { |name, value| equal(name, value) }
        assert_equal 1, paths.count { |path| solver.ask(path.conditions + known, path.unknowns).is_a?(Satisfiable) }
      end
    end
  end

  def test_code_that_changes_between_runs_is_reported
    runs = 0
    outcomes = Exploration.paths(:a) { |a| a < (runs += 1) }.map(&:outcome)
    assert_includes outcomes.grep(NoTranslation).map(&:reason), "it doesn't do the same thing each time it runs"

    runs = 0
    outcomes = Exploration.paths(:a) { |a| (runs += 1) == 1 && a < 1 }.map(&:outcome)
    assert_includes outcomes.grep(NoTranslation).map(&:reason), "it doesn't do the same thing each time it runs"
  end

  def test_an_unknown_value_kept_from_an_earlier_path_is_reported
    kept = nil
    outcomes = Exploration.paths(:a) do |a|
      (kept ||= a) < 1
    rescue Exception
      a < 1
    end.map(&:outcome)

    assert_includes outcomes.grep(NoTranslation).map(&:reason), "it keeps an unknown value after its path has ended"
  end

  def test_two_unknowns_need_two_names
    assert_raises(ArgumentError) { Exploration.paths(:a, :a) { |a, b| a + b } }
  end

  def test_the_message_says_where_and_what_to_do_next
    message = Exploration.paths(:a) { |a| a**2 }.first.outcome.message
    assert_match(/\AThe prover can't follow this code: Integer#\*\* isn't translated yet, at .*exploration_test\.rb:\d+\.$/, message)
    assert_match(/^Next: write x \* x, or accept .*accept: :searched.*, until it is translated\.\z/, message)

    message = Exploration.paths(:a) { |a| a.gcd(2) }.first.outcome.message
    assert_match(/Integer#gcd can't be translated for an unknown value, at /, message)
    assert_match(/^Next: write it with \+, .*, or accept .*"your reason"\.\z/, message)
  end

  class Code < String; end

  # Every text that an app is given is kept as a plain String.
  def test_a_text_is_no_instance_of_a_subclass
    assert_equal [false], Exploration.paths(:a) { |a| Code === SymbolicText.new(a, a) }.map { |path| path.outcome.value }
  end

  # Each of these answers without asking the unknown value, and would be wrong for some.
  def test_what_never_asks_has_no_translation
    table = { 3 => 1 }.compare_by_identity
    assert_no_translation { |a| table[a] }
    assert_no_translation { |a| table.key?(a) }
    assert_no_translation { |a| [table].dig(0, a) }
    assert_no_translation { |a| [a].map(&table.method(:[])) }
    assert_no_translation { |a| Set[3].compare_by_identity.include?(a) }
    assert_no_translation { |a| Kernel.instance_method(:is_a?).bind_call(a, Integer) }
    assert_no_translation { |a| Marshal.load(Marshal.dump([a])) }
    assert_no_translation { |a| (a..100).size }
    assert_no_translation { |a| a.instance_of?(3) rescue 0 }
    assert_no_translation { |a| Ractor.shareable?(a) }
    assert_no_translation { |a| Encoding.compatible?(SymbolicText.new(a, a), "a") }
    assert_no_translation { |a| catch(12) { throw a } rescue 0 }
    assert_no_translation { |a| 12.method(:eql?).super_method.call(a) }
    assert_no_translation { |a| Pinky::Internal.id(Sailing, 1).equal?(SymbolicId.new(a)) }
  end

  class Relay < Queue
    alias give push
  end

  class Table < Hash
    alias has key?
  end

  class Names < Set
    alias has include?
  end

  module Has
    refine(Hash) { def has(value) = key?(value) }
  end
  using Has

  # Most calls go no further than their name, their class and their receiver (#93). Each of these has a name of its own for
  # what the watch looks for, or gets to it in another way.
  def test_no_other_name_or_way_gets_a_call_past_the_watch
    table = { 7 => true }.compare_by_identity
    handed = "it hands something to another thread, or waits for one"
    identity = "it looks something up by identity"
    {
      handed => [
        ->(a) { Relay.new.give(a) },
        ->(a) { Queue.new.send(:<<, a) },
        ->(a) { Queue.new.method(:push).call(a) },
        ->(a) { Fiber.new { Queue.new.push(a) }.resume },
        ->(a) { Queue.new.tap { |one| one.singleton_class.send(:alias_method, :give, :push) }.give(a) }
      ],
      identity => [
        ->(a) { Table.new.compare_by_identity.has(a) },
        ->(a) { Names.new.compare_by_identity.has(a) },
        ->(a) { table.has(a) },
        ->(a) { table.method(:key?).call(a) },
        ->(a) { table.__send__(:fetch, a, 1) },
        ->(a) { Fiber.new { table[a] }.resume },
        ->(a) { Enumerator.new { |out| out << table.key?(a) }.next }
      ],
      "it uses throw, which looks for the object itself" => [->(a) { catch(7) { send(:throw, a) } rescue false }],
      "it starts a thread or a process" => [->(a) { Thread.send(:new) { a } }],
      "it turns on a TracePoint or set_trace_func, and what that does can't be seen" => [
        ->(_) { Fiber.new { TracePoint.new(:c_call) { nil }.enable { nil } }.resume },
        ->(_) { Kernel.send(:set_trace_func, nil) }
      ]
    }.each do |reason, codes|
      codes.each do |code|
        outcome = Exploration.paths(:a, &code).first.outcome

        assert_equal [NoTranslation, reason], [outcome.class, outcome.reason], code.source_location.join(":")
      end
    end
  end

  # `matters?` writes the names out, for speed. One that is missing there would be a call that the watch never sees.
  def test_every_name_that_the_watch_asks_about_gets_through
    watch = Pinky::Internal::Prover::Watch
    names = %i[HOOK_NAMES ENDS BINDS RAISES WAITS IN_PTY].flat_map { |list| watch.const_get(list) } + %i[STARTS PROGRAMS].flat_map { |list| watch.const_get(list).keys }
    names << :pinky_pipe
    walk = Pinky::Internal::Prover::Walk.new([], max_questions: 1)

    assert_equal [], names.reject { |name| watch.new.send(:matters?, walk, name, Object, nil) }
    refute watch.new.send(:matters?, walk, :other, Object, nil)
  end

  # The same in a thread that was already running, where the call is one that the code asked for.
  def test_another_name_is_noticed_in_another_thread
    asked = answered = nil
    worker = Thread.new do
      loop do
        next Thread.pass unless asked

        value, = asked
        asked = nil
        answered = [Table.new.compare_by_identity.has(value)]
      end
    end

    assert_no_translation do |a|
      answered = nil
      asked = [a]
      Thread.pass until answered
      answered.first
    end
  ensure
    worker&.kill
  end

  # Its `raise` never raises: making the exception leaves the method that raised it.
  class Leaves < StandardError
    def initialize(leave)
      @leave = leave
      super()
    end

    def exception(*) = @leave.call
  end

  def self.leaves
    raise Leaves.new(proc { return })
  end

  # A `raise` of the code's own is remembered until the next call, whatever its name (#93). Without that, the TypeError
  # that Ruby raises at the same depth would pass for the code's own, and the path for one that returns 1.
  def test_a_raise_that_never_raises_is_forgotten_at_the_next_call
    outcome = Exploration.paths(:a) do |a|
      self.class.leaves
      5.gcd(a) rescue 1 # As deep in the stack as the `raise` above.
    end.first.outcome

    assert_instance_of NoTranslation, outcome
    assert_includes outcome.reason, "Ruby raises a TypeError"
  end

  # Once another thread has ended the walk, any call of the code counts toward stopping it (#93), also one that the watch
  # would otherwise pass over.
  def test_code_that_only_computes_is_stopped_once_another_thread_ended_its_walk
    table = { 7 => true }.compare_by_identity
    asked = ended = went_on = nil
    worker = Thread.new do
      Thread.pass until asked
      table.key?(asked.first) rescue nil
      ended = true
    end

    assert_no_translation do |a|
      asked = [a]
      nil until ended
      100_000.times { 12.gcd(8) }
      went_on = true
    end
    refute went_on
  ensure
    worker&.kill
  end

  # An error message often names the value. The error stays one, and an answer made from the words doesn't.
  def test_a_value_put_into_words
    error = Exploration.paths(:a) { |a| raise "bad #{a}" }.first.outcome
    assert_instance_of Raised, error
    assert_match(/Integer#to_s/, error.written.reason)
    assert_no_translation { |a| "#{a}" == "7" }
  end

  def test_an_exit_is_an_error_of_the_code
    assert_instance_of SystemExit, Exploration.paths(:a) { exit(0) }.first.outcome.error
  end

  def test_the_characters_of_a_text_have_no_translation
    [
      ->(t) { t.strip == "a" }, ->(t) { "a" == t.strip }, ->(t) { t.strip.length }, ->(t) { t.strip.frozen? }, ->(t) { t.strip == t }, ->(t) { t.lstrip.empty? },
      ->(t) { t == +"" << t }, ->(t) { t == Class.new { def to_str = "a" }.new }, ->(t) { "a".eql?(t) }, ->(t) { "a".equal?(t) }, ->(t) { ["a"] - [t] },
      ->(t) { "#{t}!" }, ->(t) { t =~ /a/ }, ->(t) { /a/.match?(t) }, ->(t) { { "a" => 1 }[t] },
      ->(t) { t <=> "a" }, ->(t) { t + "a" }, ->(t) { t.bytesize }, ->(t) { Float(t, exception: false) },
      ->(t) { t.between?("a", "b") }
    ].each { |code| assert_no_translation { |a| code.call(SymbolicText.new(a, a)) } }
  end

  def test_what_a_text_answers_without_its_characters
    outcome = Exploration.paths(:a) do |a|
      text = SymbolicText.new(a, a)
      [String === text, text.is_a?(String), text.class, text == text, text == 3, text.nil?, (-text) == text]
    end.first.outcome
    assert_equal [true, true, String, true, false, false, true], outcome.value
  end

  def test_two_ids_are_the_same_when_their_numbers_are
    paths = Exploration.paths(:a, :b) { |a, b| [SymbolicId.new(a) == SymbolicId.new(b), SymbolicId.new(a) == 3] }

    assert_equal [[true, false], [false, false]], paths.map { |path| path.outcome.value }
    assert_no_translation { |a| SymbolicId.new(a) == Pinky::Internal.id(Sailing, 1) }
    assert_no_translation { |a| SymbolicId.new(a).kind }
  end

  private

  def assert_hooked
    outcomes = Exploration.paths(:a) { |a| a < 1 }.map(&:outcome)

    assert_equal ["a TracePoint, set_trace_func or Ractor is on, and what it does can't be seen"], outcomes.map(&:reason)
  end

  def assert_no_translation(&code)
    assert_equal [NoTranslation], Exploration.paths(:a, &code).map { |path| path.outcome.class }.uniq
  end

  # Values with which boarding overloads the ferry, or nil when there are none.
  def overloaded(&guard)
    paths = Exploration.paths(:capacity, :aboard, :passengers) do |capacity, aboard, passengers|
      sailing = Sailing.new(capacity:, aboard:)
      next :impossible unless sailing.aboard <= sailing.capacity && passengers >= 1
      next :refused unless guard.call(sailing, passengers)

      after = sailing.with(aboard: sailing.aboard + passengers)
      after.aboard <= after.capacity ? :kept : :broken
    end
    answers = Solver.open do |solver|
      paths.select { |path| path.outcome.value == :broken }.map { |path| solver.ask(path.conditions, path.unknowns) }
    end
    refute_empty answers
    answers.grep(Satisfiable).first&.model
  end

  def equal(name, value) = Term.apply(:"=", Term::Unknown.new(name), Term::Constant.new(value))
end
