# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tempfile"
require "timeout"
require "pinky/internal/prover"

class SolverTest < Minitest::Test
  include Pinky::Internal::Prover

  X = Term::Unknown.new(:x)
  Y = Term::Unknown.new(:y)

  def test_conditions_that_can_hold_come_with_values
    answer = ask([less(X, number(0)), equal(Term.apply(:*, X, Y), number(-6)), equal(Y, number(2))])

    assert_equal Satisfiable.new(model: { x: -3, y: 2 }), answer
  end

  def test_values_are_exact_whatever_their_size
    [0, 2**64, -(10**40)].each { |value| assert_equal value, ask([equal(X, number(value))]).model[:x] }
  end

  def test_an_unknown_that_no_condition_mentions_has_a_value_too
    assert_kind_of Integer, ask([]).model.fetch(:y)
  end

  def test_conditions_that_cannot_hold
    assert_equal Unsatisfiable.new, ask([less(X, Y), less(Y, X)])
  end

  def test_each_question_starts_clean
    Solver.open do |solver|
      assert_equal Unsatisfiable.new, solver.ask([less(X, X)], [:x])
      assert_instance_of Satisfiable, solver.ask([], [:x])
    end
  end

  def test_a_name_that_smt_lib_uses_is_a_name_like_any_other
    assert_equal({ mod: 1, "é b": 2 }, Solver.open do |solver|
      conditions = [equal(Term::Unknown.new(:mod), number(1)), equal(Term::Unknown.new(:"é b"), number(2))]
      solver.ask(conditions, %i[mod é\ b])
    end.model)
  end

  def test_a_question_that_takes_too_much_work_is_unsettled
    answer = Solver.open(max_work: 1_000) { |solver| solver.ask(cubes, %i[x y z]) }

    assert_equal Unsettled.new("Z3 reached its limit of 1000 units of work"), answer
    assert_match(/^Next: simplify the arithmetic .*accept: :searched/, answer.message)
  end

  def test_the_solver_answers_again_after_an_unsettled_question
    Solver.open(max_work: 1_000) do |solver|
      solver.ask(cubes, %i[x y z])
      assert_nil solver.timed_out_after
      assert_equal Unsatisfiable.new, solver.ask([less(X, X)], [:x])
    end
  end

  def test_a_solver_that_stops_responding_leaves_the_question_unsettled
    with_program("exec sleep 60") do |command|
      answer, seconds = Solver.open(command:, timeout: 0.2) { |solver| [solver.ask([], []), solver.timed_out_after] }
      assert_equal "Z3 took more than 0.2 seconds", answer.reason
      assert_match(/^Next: run the check again when the machine is less busy\.\z/, answer.message)
      assert_equal 0.2, seconds
    end
  end

  def test_an_interrupted_question_never_answers_the_next_one
    with_program("while read line; do case $line in *check-sat*) sleep 0.3; echo unsat;; esac; done") do |command|
      Solver.open(command:) do |solver|
        assert_raises(Timeout::Error) { Timeout.timeout(0.1) { solver.ask([], []) } }
        started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        assert_equal Unsatisfiable.new, solver.ask([], [])
        assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - started, :>=, 0.3
      end
    end
  end

  def test_an_answer_that_makes_no_sense_is_never_taken_for_one
    ["read line; echo '(error \"no\")'", "exit 0"].each do |script|
      with_program(script) do |command|
        error = assert_raises(SolverFault) { Solver.open(command:) { |solver| solver.ask([], []) } }
        assert_match(/^Next: /, error.message)
      end
    end
  end

  def test_a_missing_solver_says_how_to_install_it
    error = assert_raises(SolverMissing) { Solver.open(command: "no-such-z3") { |solver| solver.ask([], []) } }

    assert_match(/"no-such-z3"/, error.message)
    assert_match(/^Next: install Z3/, error.message)
  end

  def test_an_app_that_loads_pinky_does_not_load_the_prover
    script = 'require "pinky"; print defined?(Pinky::Internal::Prover).inspect'
    output, = Open3.capture2(RbConfig.ruby, "-I", File.expand_path("../../lib", __dir__), "-e", script)

    assert_equal "nil", output
  end

  private

  def ask(conditions) = Solver.open { |solver| solver.ask(conditions, %i[x y]) }

  def number(value) = Term::Constant.new(value)
  def less(left, right) = Term.apply(:<, left, right)
  def equal(left, right) = Term.apply(:"=", left, right)

  # x³ + y³ = z³, all above zero: true of no integers, and far beyond a small limit.
  def cubes
    z = Term::Unknown.new(:z)
    cube = ->(term) { Term.apply(:*, term, term, term) }
    [*[X, Y, z].map { |term| less(number(0), term) }, equal(Term.apply(:+, cube.(X), cube.(Y)), cube.(z))]
  end

  # Runs in place of Z3, and ignores Z3's options.
  def with_program(script)
    Tempfile.create("z3") do |file|
      file.write("#!/bin/sh\n#{script}\n")
      file.chmod(0o755)
      file.close
      yield file.path
    end
  end
end
