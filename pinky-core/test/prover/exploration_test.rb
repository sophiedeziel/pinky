# frozen_string_literal: true

require "minitest/autorun"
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
    assert_equal "(+ |unknown a| |unknown b|)", path.outcome.value.term.to_smt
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
    assert_equal "Integer#** has no translation for an unknown value", outcomes.first.reason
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
    assert_no_translation { |a| Ractor.new(a) { |b| 5.gcd(b) rescue 1 } }
  end

  def test_a_type_error_in_a_thread_that_was_already_running_is_noticed
    questions = Queue.new
    answers = Queue.new
    worker = Thread.new { answers << (5.gcd(questions.pop) rescue 1) }

    assert_no_translation { |a| questions << a; answers.pop }
  ensure
    worker.kill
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

    assert_match(/\AThe prover can't follow this code: Integer#\*\* .*, at .*exploration_test\.rb:\d+\.$/, message)
    assert_match(/^Next: change the code .*accept: :searched/, message)
  end

  private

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
