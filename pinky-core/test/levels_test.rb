# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/proof"

# Each rule's guarantee level, accepting a lower one, and what checks nothing (#26; RFC 0007, "Guarantee levels" and
# "Checks that check nothing"; RFC 0008, "Accepting a lower level").
class LevelsTest < Minitest::Test
  Levels = Pinky::Internal::Levels

  # An account whose balance is never negative, as in ProofTest. `rule` is the invariant's block and `accept` its
  # keywords, `name` the label's rule, and `more` adds to the aggregate.
  def self.bank(rule: proc { |a| a.balance >= 0 }, accept: {}, guard: proc { |a, i| i.amount <= a.balance }, exposes: %i[open deposit withdraw], more: nil)
    Module.new do
      extend Pinky::Module
      opened = const_set(:Opened, Class.new(Pinky::Event) { field :label, String })
      moved = const_set(:Moved, Class.new(Pinky::Event) { field :amount, Integer })
      account = const_set(:Account, Class.new(Pinky::Aggregate) {
        field :balance, Integer
        field :label, String
        invariant("the balance is never negative", refusal: :too_much, **accept, &rule)
        class_exec(&more) if more
        evolve do
          creates(opened) { |e| new(balance: 0, label: e.label) }
          on(moved) { |a, event| a.with(balance: a.balance + event.amount) }
        end
      })
      const_set(:Open, Class.new(Pinky::Operation) {
        creates account
        emits opened
        define_method(:decide) { |_input| [opened.new(label: "a")] }
      })
      const_set(:Deposit, Class.new(Pinky::Operation) {
        changes account
        emits moved
        input { field :amount, Integer, min: 1, max: 2 }
        define_method(:decide) { |_account, input| [moved.new(amount: input.amount)] }
      })
      const_set(:Withdraw, Class.new(Pinky::Operation) {
        changes account
        emits moved
        input { field :amount, Integer, min: 1 }
        requires("the account holds the amount", refusal: :too_much, &guard)
        define_method(:decide) { |_account, input| [moved.new(amount: -input.amount)] }
      })
      exposes(*exposes)
    end
  end

  def bank(...) = self.class.bank(...)
  def levels(mod, **) = Pinky::Internal::Proof.run(mod, **).levels
  def level(mod, sentence = "the balance is never negative", **) = levels(mod, **).rules.find { |g| g.sentence == sentence }

  # The prover can't compare a text with a literal, so this rule is searched at most.
  UNFOLLOWED = proc { |a| a.balance >= 0 && a.label != "x" }

  def test_a_rule_that_every_step_keeps_is_proved_and_passes
    rule = level(BANK)

    assert_equal [:proved, true, nil], [rule.level, rule.pass?, rule.reason]
    assert_equal "proved", rule.words
  end
  BANK = bank

  def test_searched_says_its_bounds_in_plain_words_and_fails_without_accept
    rule = level(bank(rule: UNFOLLOWED))

    assert_equal :searched, rule.level
    assert_equal "searched up to 5 steps, with 2 of each kind and a few sample values per field", rule.words
    assert_match(/The prover can't follow this code/, rule.reason)
    refute rule.pass?
    assert_match(/Pinky expects :proved of this rule/, rule.problems.join)
  end

  def test_accepting_the_lower_level_with_a_reason_passes
    rule = level(bank(rule: UNFOLLOWED, accept: { accept: :searched, because: "the label is compared with a literal" }))

    assert_equal [:searched, true, []], [rule.level, rule.pass?, rule.notes]
  end

  def test_accept_needs_a_reason_that_isnt_empty
    [{ accept: :searched }, { accept: :searched, because: "  " }].each do |accept|
      rule = level(bank(rule: UNFOLLOWED, accept:))

      refute rule.pass?, accept.inspect
      assert_match(/needs a reason/, rule.problems.join)
    end
  end

  def test_a_rule_above_what_the_app_accepts_passes_and_says_to_remove_the_line
    rule = level(bank(accept: { accept: :searched, because: "it used to multiply two amounts" }))

    assert_equal [:proved, true], [rule.level, rule.pass?]
    assert_match(/above the level the app accepts.*\nNext: remove accept: and because:/, rule.notes.join)
  end

  def test_a_rule_below_what_the_app_accepts_fails
    rule = level(bank(rule: UNFOLLOWED, guard: proc { true }, accept: { accept: :searched, because: "a reason" }))

    assert_equal :runtime, rule.level
    refute rule.pass?
  end

  # RFC 0008, "A gap in Pinky is not the app's choice".
  def test_a_flows_postcondition_is_searched_as_pinkys_gap_and_needs_no_accept
    rule = level(PAIRS, "the box is empty")

    assert_equal [:searched, :searched, true, true], [rule.level, rule.expected, rule.pinkys, rule.pass?]
    assert_match(/gap in Pinky/, rule.reason)
  end

  module Pairs
    extend Pinky::Module
    exposes :open_two

    class Opened < Pinky::Event; end

    class Box < Pinky::Aggregate
      field :items, Integer
      evolve { creates(Opened) { |_| new(items: 0) } }
    end

    class Open < Pinky::Operation
      creates Box
      emits Opened
      def decide(_input) = [Opened.new]
    end

    class OpenTwo < Pinky::Flow
      part Open
      ensures("the box is empty") { |_before, after, _input| after.box.items.zero? }
    end
  end
  PAIRS = Pairs

  def test_a_level_this_version_doesnt_know_is_never_a_pass
    rule = level(BANK).with(level: :proved_for_any_size)

    refute rule.pass?
    refute Levels.at_least?(:proved_for_any_size, :runtime)
    refute Levels.at_least?(:proved, :proved_for_any_size)
    assert_match(/doesn't know, so it isn't a pass/, rule.words)
  end

  # The whole search has 35 states, and Withdraw is accepted well before 20.
  def test_a_search_that_stopped_early_never_reads_like_one_that_finished
    rules = levels(bank(rule: UNFOLLOWED), bounds: Pinky::Internal::Search::BOUNDS.with(states: 20))
    rule = rules.rules.first

    assert_equal :searched, rule.level
    assert_equal "searched, stopped early: at 20 states, before every run of up to 5 steps was played, with 2 of each kind " \
                 "and a few sample values per field", rule.words
  end

  # tickoff's tasks before #70: no run created one, so their rules weren't searched.
  def test_a_rule_on_an_aggregate_no_run_creates_is_not_searched
    found = levels(bank(rule: UNFOLLOWED, exposes: %i[withdraw]))
    rule = found.rules.first

    assert_equal :runtime, rule.level
    assert_match(/No run of the search created any .*Account, so it never checked this rule/, rule.reason)
    never = found.vacuous.find { |v| v.what == :never_created }
    assert_equal :never_seen, never.evidence
    assert_match(/\ANever seen within the search's bounds: no run created any .*Account, so its rule wasn't searched/, never.message)
  end

  # A guard that no call passes: Withdraw's postconditions hold of nothing, so it proves nothing about them.
  def test_a_rule_that_only_holds_behind_a_guard_no_call_passes_is_not_proved
    mod = bank(guard: proc { |_a, i| i.amount < 0 }, more: nil)
    mod.const_get(:Withdraw).ensures("the balance goes down") { |before, after, _i| after.balance < before.balance }
    found = levels(mod)
    rule = found.rules.find { |g| g.sentence == "the balance goes down" }

    assert_equal %i[never_passes shown_impossible], found.vacuous.find { |v| v.what == :never_passes }.then { [_1.what, _1.evidence] }
    assert_equal :runtime, rule.level
    assert_match(/\Ashown impossible: no call of .*Withdraw gets past/, rule.reason)
    assert found.vacuous.any? { |v| v.what == :never_accepted && v.evidence == :never_seen }
  end

  def test_a_rule_true_whatever_the_state_is_not_proved
    rule = level(bank(more: proc { invariant("the label is a text") { |a| a.label.length >= 0 } }), "the label is a text")

    refute_equal :proved, rule.level
    assert_match(/shown impossible: the rule "the label is a text" .* is true whatever the state/, rule.reason)
  end

  def test_contradictory_invariants_prove_nothing
    found = levels(bank(more: proc { invariant("the balance is below 0") { |a| a.balance.negative? } }))

    assert found.vacuous.any? { |v| v.what == :contradictory && v.evidence == :shown_impossible }
    assert(found.rules.none? { |g| g.level == :proved })
  end

  # RFC 0004: every guard can refuse, and every move of a machine can happen.
  def test_a_guard_that_never_refuses_is_a_finding_never_seen
    found = levels(bank(guard: proc { |_a, i| i.amount >= 1 }))

    never = found.vacuous.find { |v| v.what == :never_refuses }
    assert_equal :never_seen, never.evidence
    assert_match(/the guard "the account holds the amount" of .*Withdraw never refused a call/, never.message)
  end

  def test_a_status_no_run_reaches_and_a_line_no_run_takes_are_findings
    found = levels(MACHINE)
    assert_equal [[:never_reached, :closed]], found.vacuous.select { |v| v.what == :never_reached }.map { [_1.what, _1.subject] }
    assert_equal 1, found.vacuous.count { |v| v.what == :never_moves }
  end

  module Doors
    extend Pinky::Module
    exposes :build

    class Built < Pinky::Event; end
    class Shut < Pinky::Event; end

    class Door < Pinky::Aggregate
      field :width, Integer
      machine :status, refusal: :closed do
        on Built, to: :open
        on Shut, from: :open, to: :closed
      end
      evolve do
        creates(Built) { |_| new(width: 1) }
        on Shut
      end
    end

    class Build < Pinky::Operation
      creates Door
      emits Built
      def decide(_input) = [Built.new]
    end
  end
  MACHINE = Doors
end
