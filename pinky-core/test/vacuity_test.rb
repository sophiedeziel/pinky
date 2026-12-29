# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/proof"

# The checks that check nothing which the solver can show (RFC 0007, "Checks that check nothing").
class VacuityTest < Minitest::Test
  Proof = Pinky::Internal::Proof
  Prover = Pinky::Internal::Prover

  SOUND = proc { |a| a.balance >= 0 }

  # An account and its withdrawal. `rules` are its invariants by sentence, `guard` and `ensure_that` the operation's.
  def self.bank(rules: { "the balance is never negative" => SOUND }, guard: proc { |a, i| i.amount <= a.balance },
                ensure_that: proc { |before, after, i| after.balance == before.balance - i.amount }, min: nil)
    Module.new do
      extend Pinky::Module
      moved = const_set(:Moved, Class.new(Pinky::Event) { field :amount, Integer })
      account = const_set(:Account, Class.new(Pinky::Aggregate) {
        field :balance, Integer, min: min
        field :name, String
        rules.each { |sentence, rule| invariant(sentence, &rule) }
        evolve { on(moved) { |a, event| a.with(balance: a.balance + event.amount) } }
      })
      const_set(:Withdraw, Class.new(Pinky::Operation) {
        changes account
        emits moved
        input { field :amount, Integer, min: 1 }
        requires("the account holds the amount", refusal: :too_much, &guard)
        ensures("the amount is taken", &ensure_that)
        define_method(:decide) { |_account, input| [moved.new(amount: -input.amount)] }
      })
    end
  end

  # Every finding of the three checks, on the account and on its withdrawal.
  def findings(**)
    mod = self.class.bank(**)
    account = mod.const_get(:Account)
    withdraw = mod.const_get(:Withdraw)
    Prover::Solver.open do |solver|
      Proof::Ending.refused do
        vacuity = Proof::Vacuity.new(solver)
        vacuity.never_passes(withdraw) + vacuity.contradictory(account) + vacuity.true_invariants(account) +
          vacuity.true_postconditions(withdraw)
      end
    end
  end

  def assert_shown(what, sentence, **)
    found = findings(**)

    assert_equal [[what, sentence, :shown_impossible]], found.map { |one| [one.what, one.subject&.sentence, one.evidence] }
    assert_match(/\A#{what == :always_true ? "protects nothing" : "shown impossible"}: .*\nNext: .*\z/, found.first.message)
  end

  def test_a_guard_that_no_input_passes_is_found
    assert_shown :never_passes, "the account holds the amount", guard: proc { |_, i| i.amount < 0 }
  end

  def test_a_guard_that_contradicts_an_invariant_is_found
    assert_shown :never_passes, "the account holds the amount", guard: proc { |a, _| a.balance < 0 }
  end

  def test_an_invariant_that_the_field_limits_already_say_is_found
    assert_shown :always_true, "the balance is never negative", min: 0
  end

  def test_a_postcondition_that_is_true_whatever_happens_is_found
    assert_shown :always_true, "the amount is taken", ensure_that: proc { |_, a, _| a.balance == a.balance }
  end

  def test_invariants_that_allow_no_state_are_found
    found = findings(rules: { "over five" => proc { |a| a.balance > 5 }, "under three" => proc { |a| a.balance < 3 } })

    # No state keeps them, so no call gets past the guards either.
    assert_equal %i[never_passes contradictory], found.map(&:what)
    assert_nil found.last.subject
    assert_includes found.last.message, '"over five" and "under three"'
  end

  def test_a_sound_module_has_no_finding
    assert_empty findings
  end

  # The prover doesn't translate Integer#bit_length, so it can't show anything, even of rules that are vacuous.
  def test_code_that_the_prover_cannot_follow_has_no_finding
    assert_empty findings(rules: { "the balance is short" => proc { |a| a.balance.bit_length >= 0 } },
                          guard: proc { |a, _| a.balance.bit_length.negative? },
                          ensure_that: proc { |_, a, _| a.balance.bit_length == a.balance.bit_length })
  end
end
