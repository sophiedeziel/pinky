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
      extend Pinky::BoundedContext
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

  SPACES = /\A[[:space:]]*\z/
  # Blank to `strip` and of one character, so a space or the NUL: Z3 doesn't know that no other text is (#173).
  ONE_BLANK = "a name of one character that strip takes"
  STRIPPED = proc { |a| a.name.length != 1 || !a.name.strip.empty? }

  def blank_rule(&either) = { ONE_BLANK => proc { |a| STRIPPED.call(a) || either.call(a.name) } }

  def test_a_rule_that_every_blank_character_keeps_protects_nothing
    assert_shown :always_true, ONE_BLANK, rules: blank_rule { |name| name == "\0" || name.match?(SPACES) }
    six = [" ", "\t", "\n", "\v", "\f", "\r"]
    assert_shown :always_true, ONE_BLANK, rules: blank_rule { |name| name == "\0" || six.any? { |space| name == space } }
  end

  # Their twins, which a real text breaks: a space, the NUL, a Unicode space, or a blank text of two characters.
  def test_a_rule_that_a_blank_text_breaks_is_not_found
    five = [" ", "\t", "\n", "\v", "\f"]
    twins = [proc { |name| name == "\0" }, proc { |name| name.match?(SPACES) }, proc { |name| name == "\0" || five.any? { |space| name == space } }]
    twins.each { |twin| assert_empty findings(rules: blank_rule(&twin)) }
    wide = { "a Unicode space" => proc { |a| a.name.length != 1 || a.name.strip.empty? || !a.name.match?(SPACES) || a.name == "\u00A0" } }
    assert_empty findings(rules: wide)
    # Blank by the pattern, and maybe to `strip`: a space that it leaves breaks it.
    six = [" ", "\t", "\n", "\v", "\f", "\r"]
    unicode = { "a space" => proc { |a| a.name.length != 1 || !a.name.match?(SPACES) || six.any? { |space| a.name == space } || a.name == "\u00A0" } }
    assert_empty findings(rules: unicode)
    two = { "two blank characters" => proc { |a| a.name.length != 2 || !a.name.strip.empty? || a.name.match?(SPACES) || a.name == "\0\0" } }
    assert_empty findings(rules: two)
  end

  # A rule that a blank text breaks only beside one balance: the NUL with 7 (#418). Leaving out a kind keeps the model's
  # integers, but a condition about the characters of a text names only its length and its number, so no other integer can
  # make a text of the kind answer. Its twin, which no balance lets a blank character break, protects nothing.
  def test_a_rule_that_a_blank_text_breaks_beside_one_integer_is_not_found
    beside = { ONE_BLANK => proc { |a| STRIPPED.call(a) || a.name.match?(SPACES) || a.balance != 7 } }
    assert_empty findings(rules: beside)
    twin = { ONE_BLANK => proc { |a| STRIPPED.call(a) || a.name == "\0" || a.name.match?(SPACES) || a.balance != 7 } }
    assert_shown :always_true, ONE_BLANK, rules: twin
  end

  # What is left out as a kind with no real text must be every real text of it: a blank text is made of the seven
  # characters that `strip` takes (UnicodeTranslationTest), and the others here stand for every one it leaves.
  def test_every_text_of_a_small_blank_kind_is_tried
    unknowns = Proof::Unknowns.new("state", [])
    characters = ["\0", "\t", "\n", "\v", "\f", "\r", " ", "a", "\u00A0"]
    (1..3).each do |length|
      texts = characters.repeated_permutation(length).map(&:join)
      kinds = texts.group_by { |text| Prover::SymbolicText.number(text).then { |number| [number.negative?, number.abs % 3] } }
      [0, 1, 2].each do |left|
        assert_equal kinds.fetch([true, left], []).sort, unknowns.send(:of_kind, length, -3 - left).sort
      end
    end
  end

  # A text that the code compared with another one isn't left out: what the solver gave the other may be all that keeps
  # the real one from answering. Here a NUL would, unless the other text is the NUL too.
  def test_a_text_compared_with_another_one_is_never_left_out
    fields = Class.new(Pinky::Aggregate) { field(:name, String) && field(:other, String) }.fields
    names = %i[name other].map { |name| [:"state #{name}", :"state #{name}, its characters"] }
    (length, characters), (other_length, other_characters) = names.map { |both| both.map { |name| Prover::Term::Unknown.new(name) } }
    nul = Prover::SymbolicText.number("\0")
    model = { names[0][0] => 1, names[0][1] => nul - 3, names[1][0] => 1, names[1][1] => nul }
    differ = Prover::Term.apply(:not, Prover::SymbolicText.same(length, characters, other_length, other_characters))
    alone = Prover::Term.apply(:not, Prover::Term.apply(:"=", characters, Prover::Term::Constant.new(nul)))

    assert_nil Proof::Unknowns.new("state", fields).unreal(model, [differ])
    refute_nil Proof::Unknowns.new("state", fields).unreal(model, [alone])
    # Nor is a text that isn't blank: the kinds of those are too large to try whole.
    kept = Prover::Term.apply(:not, Prover::SymbolicText.stripped_away(characters))
    assert_nil Proof::Unknowns.new("state", fields).unreal(model.merge(names[0][1] => 3), [kept])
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
