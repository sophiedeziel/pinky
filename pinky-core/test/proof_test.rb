# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "timeout"
require "tmpdir"
require "pinky/internal/proof"

# Rules proved by induction over the app's own code, and what happens when they can't be (RFC 0007).
class ProofTest < Minitest::Test
  Proof = Pinky::Internal::Proof
  Prover = Pinky::Internal::Prover

  # One module with an account whose balance is never negative. `parts` replaces what a test is about.
  def self.bank(rule: proc { |a| a.balance >= 0 }, guard: proc { |a, i| i.amount <= a.balance }, decide: nil, exposes: %i[open deposit withdraw], more: nil)
    Module.new do
      extend Pinky::Module
      opened = const_set(:Opened, Class.new(Pinky::Event))
      moved = const_set(:Moved, Class.new(Pinky::Event) { field :amount, Integer })
      account = const_set(:Account, Class.new(Pinky::Aggregate) {
        field :balance, Integer
        invariant("the balance is never negative", refusal: :too_much, &rule)
        class_exec(&more) if more
        evolve do
          creates(opened) { |_| new(balance: 0) }
          on(moved) { |a, event| a.with(balance: a.balance + event.amount) }
        end
      })
      const_set(:Open, Class.new(Pinky::Operation) {
        creates account
        emits opened
        define_method(:decide) { |_input| [opened.new] }
      })
      const_set(:Deposit, Class.new(Pinky::Operation) {
        changes account
        emits moved
        input { field :amount, Integer, min: 1 }
        define_method(:decide) { |_account, input| [moved.new(amount: input.amount)] }
      })
      const_set(:Withdraw, Class.new(Pinky::Operation) {
        changes account
        emits moved
        input { field :amount, Integer, min: 1 }
        requires("the account holds the amount", refusal: :too_much, &guard) if guard
        define_method(:decide, &(decide || proc { |_account, input| [moved.new(amount: -input.amount)] }))
      })
      exposes(*exposes)
    end
  end

  def bank(...) = self.class.bank(...)
  def claims(mod, **) = Proof.run(mod, **).claims
  def claim(mod, sentence = "the balance is never negative", **) = claims(mod, **).find { |c| c.rule.respond_to?(:sentence) && c.rule.sentence == sentence }
  def findings(claim) = claim.steps.flat_map(&:findings)
  def gaps(claim) = claim.steps.flat_map(&:gaps)

  # Replaces a translation. Ruby warns about it unless the old one is taken out first.
  def translate(name, *right, &)
    Prover::SymbolicInteger.remove_method(name)
    Prover::SymbolicInteger.define_method(name, *right, &)
  end

  def refute_proved(claim, gap = nil)
    refute claim.proved?
    assert_includes gaps(claim).map(&:reason).join("\n"), gap if gap
  end

  def test_a_rule_that_creation_and_every_operation_keep_is_proved
    claim = claim(BANK)

    assert claim.proved?
    assert_equal %w[Open Deposit Withdraw], claim.steps.map { |step| step.operation.name.split("::").last }
  end
  BANK = bank

  # Another rule that fails says nothing about this one.
  def test_a_rule_that_fails_leaves_the_others_proved
    mod = bank(more: proc { invariant("it breaks at 2") { |a| a.balance == 2 ? raise("oh") : true } })

    assert claim(mod).proved?
    assert_equal [:counterexample], findings(claim(mod, "it breaks at 2")).map(&:kind).uniq
  end

  # Twelve is past every integer that the search tries, and the proof starts from a state that the search did reach.
  def test_a_broken_rule_from_a_reached_state_is_a_counterexample_with_its_run
    claim = claim(ALMOST)
    finding, *others = findings(claim)

    refute claim.proved?
    assert_empty others
    assert_equal [:counterexample, { amount: 12 }], [finding.kind, finding.input]
    assert_equal %i[accepted violation], finding.run.replay.map(&:verdict)
    assert_match(/broke the rule "the balance is never negative"\.\nNext: the guard/, finding.message)
  end
  ALMOST = bank(guard: proc { |a, i| i.amount <= a.balance || i.amount == 12 })

  # A rule is as strong as its weakest step.
  def test_the_other_steps_of_a_broken_rule_are_still_proved
    assert_equal [true, true, false], claim(ALMOST).steps.map(&:proved?)
  end

  # Balances only grow by the hundred, so 50 is never reached, but no invariant says so.
  module Hundreds
    extend Pinky::Module
    exposes :open, :grow, :spend

    class Opened < Pinky::Event; end
    class Grown < Pinky::Event; end
    class Spent < Pinky::Event; end

    class Purse < Pinky::Aggregate
      field :coins, Integer
      invariant("the coins are never negative") { |purse| purse.coins >= 0 }

      evolve do
        creates(Opened) { |_| new(coins: 0) }
        on(Grown) { |purse, _| purse.with(coins: purse.coins + 100) }
        on(Spent) { |purse, _| purse.with(coins: purse.coins - 100) }
      end
    end

    class Open < Pinky::Operation
      creates Purse
      emits Opened
      def decide(_input) = [Opened.new]
    end

    class Grow < Pinky::Operation
      changes Purse
      emits Grown
      def decide(_purse, _input) = [Grown.new]
    end

    class Spend < Pinky::Operation
      changes Purse
      emits Spent
      requires("the purse isn't empty", refusal: :empty) { |purse| purse.coins > 0 }
      def decide(_purse, _input) = [Spent.new]
    end
  end

  def test_a_broken_rule_from_a_state_no_run_reached_is_unconfirmed
    claim = claim(Hundreds, "the coins are never negative")
    finding, *others = findings(claim)

    refute claim.proved?
    assert_empty others
    assert_equal [:unconfirmed, nil], [finding.kind, finding.run]
    assert_includes 1..99, finding.state.coins
    assert_equal 2, finding.message.scan(/^Next: /).size
    assert_match(/^Next: if no run can lead there, add the invariant that is missing/, finding.message)
    assert_match(/^Next: if a run can, .*search further than 5 steps/, finding.message)
  end

  # chirp's and printfarm's (#133): only a turn to `bad` leads to the state, so no number of steps shows it when the search
  # doesn't try `bad`. Samples try 2 and not 5, and field limits neither.
  def test_an_unconfirmed_case_says_that_the_search_may_try_no_input_that_leads_there
    limits = Pinky::Internal::Search::BOUNDS.with(values: :field_limits)
    found = ->(bad, **bounds) { findings(claim(dial(bad), "the dial stays within 100", **bounds)).first }
    sampled, missed, limited = found.(2), found.(5), found.(2, bounds: limits)

    assert_equal %i[counterexample unconfirmed unconfirmed], [sampled, missed, limited].map(&:kind)
    [missed, limited].each { |finding| assert_match(/^Next: if a run can, .*The search may try no input that leads there, and then no number of steps shows it/, finding.message) }
    refute_match(/values:/, missed.message)
    assert_match(/shows it: values: field_limits_and_samples for this module in pinky\.yml tries more\.$/, limited.message)
  end

  def dial(bad)
    Module.new do
      extend Pinky::Module
      installed = const_set(:Installed, Class.new(Pinky::Event))
      turned = const_set(:Turned, Class.new(Pinky::Event) { field :to, Integer })
      dial = const_set(:Dial, Class.new(Pinky::Aggregate) {
        field :at, Integer
        invariant("the dial stays within 100") { |d| d.at <= 100 }
        evolve do
          creates(installed) { |_| new(at: 0) }
          on(turned) { |d, e| d.with(at: e.to) }
        end
      })
      const_set(:Install, Class.new(Pinky::Operation) {
        creates dial
        emits installed
        define_method(:decide) { |_input| [installed.new] }
      })
      const_set(:Turn, Class.new(Pinky::Operation) {
        changes dial
        emits turned
        input { field :to, Integer, min: 1, max: 10 }
        define_method(:decide) { |_dial, input| [turned.new(to: input.to)] }
      })
      const_set(:Jump, Class.new(Pinky::Operation) {
        changes dial
        emits turned
        define_method(:decide) { |dial, _input| [turned.new(to: dial.at == bad ? 101 : dial.at)] }
      })
      exposes :install, :turn, :jump
    end
  end

  # Playing the finding again shows nothing wrong, because the prover took + for -.
  def test_a_wrong_translation_is_a_fault_in_pinky
    right = Prover::SymbolicInteger.instance_method(:+)
    translate(:+) { |other| self - other }
    claim = claim(BANK)

    refute claim.proved?
    assert_equal [:fault], findings(claim).map(&:kind).uniq
    assert_match(/plain Ruby shows nothing wrong\.\nNext: .* it is a bug in Pinky\.\z/, findings(claim).first.message)
  ensure
    translate(:+, right)
  end

  # The other way round: the prover sees nothing, and the search has a run.
  def test_a_proof_that_the_search_contradicts_is_a_fault_in_pinky
    right = Prover::SymbolicInteger.instance_method(:<=)
    translate(:<=) { |_| false }
    claim = claim(ALL_IN)

    refute claim.proved?
    assert_equal [:fault], findings(claim).map(&:kind)
    assert_equal :violation, findings(claim).first.run.replay.last.verdict
  ensure
    translate(:<=, right)
  end
  ALL_IN = bank(guard: proc { |a, i| i.amount <= a.balance + 1 })

  def test_each_reason_that_the_prover_cannot_follow_is_kept_apart
    rule = claim(bank(guard: proc { |a, i| i.amount.even? && i.amount <= a.balance }))
    refute_proved rule, "Integer#even? isn't translated yet"
    assert_equal [:not_yet], gaps(rule).map(&:kind)
    assert_match(/\nNext: write x % 2 == 0, or accept .*, until it is translated\.\z/, gaps(rule).first.message)

    rule = claim(bank(guard: proc { |a, i| i.amount.bit_length < 9 && i.amount <= a.balance }))
    refute_proved rule, "Integer#bit_length can't be translated"
    assert_equal [:cannot], gaps(rule).map(&:kind)
  end

  # Too little work for Z3 to settle anything. The Ruby was translated, so the reason isn't the other one.
  def test_a_question_that_the_solver_cannot_settle_is_not_proved
    claim = claim(BANK, solver: { max_work: 1 })

    refute claim.proved?
    assert_equal [Prover::Unsettled], gaps(claim).map(&:class).uniq
    assert_match(/\AThe solver can't settle the question/, gaps(claim).first.message)
  end

  # An app's rescue can't turn what the prover can't follow into an answer.
  def test_code_cannot_hide_that_the_prover_is_lost
    refute_proved claim(bank(guard: proc { |a, i| (i.amount.gcd(6) == 6 rescue false) && i.amount <= a.balance })), "Integer#gcd"
  end

  # An invariant that can't be followed is not assumed, and nothing is concluded from states that it excludes.
  def test_an_invariant_that_cannot_be_followed_is_no_help_and_no_excuse
    mod = bank(guard: nil, rule: proc { |a| a.balance >= 0 }, more: proc { invariant("even") { |a| a.balance.even? } })
    refute claim(mod).proved?
    refute_proved claim(mod, "even"), "Integer#even?"
  end

  def test_an_operation_that_is_only_exposed_to_flows_can_break_a_rule
    mod = bank(guard: nil, exposes: %i[open deposit])
    finding = findings(claim(mod)).first

    refute claim(mod).proved?
    assert_equal :unconfirmed, finding.kind
    assert_match(/isn't exposed, so the search only calls it inside a flow/, finding.message)
  end

  # chirp's Write is only a part of a flow. There is no state before it, so no invariant can be missing.
  def test_a_creation_that_is_only_exposed_to_flows_is_told_to_refuse_the_input
    mod = Module.new do
      extend Pinky::Module
      exposes :write, to: :flows
      written = const_set(:Written, Class.new(Pinky::Event) { field :text, String })
      post = const_set(:Post, Class.new(Pinky::Aggregate) {
        field :text, String
        invariant("a post is short") { |p| p.text.length <= 280 }
        evolve { creates(written) { |event| new(text: event.text) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) {
        creates post
        emits written
        input { field :text, String }
        requires("the text is short", refusal: :too_long) { |input| input.text.length <= 281 }
        define_method(:decide) { |input| [written.new(text: input.text)] }
      })
    end
    finding = findings(claim(mod, "a post is short")).first

    assert_equal [:unconfirmed, 281], [finding.kind, finding.input[:text].length]
    assert_match(/^This happens when it creates with .* isn't exposed/, finding.message)
    assert_match(/^Next: correct its decide or evolve, or refuse this input with a guard\./, finding.message)
    assert_includes finding.message, "with {text: \"#{"a" * 40}\"… (281 characters)}"
    refute_match(/invariant that is missing|from nothing/, finding.message)
  end

  # chirp's Write is only a part of a flow, and another module says whether its author exists.
  # A flow finds the module of each part by its name, so both modules are given one.
  def self.posting(order: %i[write check], guard: proc { |input| input.text.length <= 281 }, check: nil, shown: %i[write_post], also: [],
                   marked: false, fails: false, answered: 0)
    accounts = Module.new do
      extend Pinky::Module
      exposes :open, *also.map { |name| :"open_#{name.downcase}" }
      exposes :check_account, *also.map { |name| :"check_#{name.downcase}" }, to: :flows
      also.each do |name|
        made = const_set(:"#{name}Opened", Class.new(Pinky::Event))
        kind = const_set(name, Class.new(Pinky::Aggregate) { field :n, Integer; evolve { creates(made) { |_| new(n: 0) } } })
        const_set(:"Open#{name}", Class.new(Pinky::Operation) { creates kind; emits made; define_method(:decide) { |_| [made.new] } })
        const_set(:"Check#{name}", Class.new(Pinky::Operation) { reads kind; answers :n })
      end
      opened = const_set(:Opened, Class.new(Pinky::Event))
      account = const_set(:Account, Class.new(Pinky::Aggregate) { field :n, Integer; evolve { creates(opened) { |_| new(n: answered) } } })
      const_set(:Open, Class.new(Pinky::Operation) { creates account; emits opened; define_method(:decide) { |_| [opened.new] } })
      const_set(:CheckAccount, Class.new(Pinky::Operation) {
        reads account
        answers :n
        input { field :text, String }
        requires("the text is fine", refusal: :no, &check) if check
      })
    end
    posts = Module.new do
      extend Pinky::Module
      exposes :write, to: :flows unless shown.include?(:write)
      exposes(*shown)
      written = const_set(:Written, Class.new(Pinky::Event) { field :text, String; field :author_id, Pinky::Id })
      post = const_set(:Post, Class.new(Pinky::Aggregate) {
        field :text, String
        invariant("a post is marked") { |p| p.text.length <= 280 } if marked
        invariant("a post is short") { |p| p.text.length <= 280 }
        evolve { creates(written) { |event| new(text: event.text) } }
      })
      write = const_set(:Write, Class.new(Pinky::Operation) {
        creates post
        emits written
        input do
          field :author_id, Pinky::Id
          field :text, String
          field :n, Integer if fails
        end
        answers :author_id
        requires("the text is short", refusal: :too_long, &guard)
        define_method(:decide) do |input|
          raise "no room for #{input.n}" if fails && input.text.length > 280

          [written.new(text: input.text, author_id: input.author_id)]
        end
      })
      parts = { write: [write, {}], check: [accounts.const_get(:CheckAccount), order.first == :check ? {} : { account_id: :author_id }] }
      const_set(:WritePost, Class.new(Pinky::Flow) {
        also.each { |name| part(accounts.const_get(:"Check#{name}")) }
        order.each { |name| part(parts[name][0], **parts[name][1]) }
      })
    end
    [accounts, posts].each { |mod| const_set("Posting#{mod.object_id}", mod) }
  end

  def written(steps: 5, rule: "a post is short", **)
    accounts, posts = self.class.posting(**)
    bounds = Pinky::Internal::Search::BOUNDS.with(steps:)
    claims = Proof.run(accounts, posts, bounds:).claims
    findings(claims.find { |c| c.on == posts.const_get(:Post) && c.rule.sentence == rule }).first
  end

  def called(finding) = finding.run.steps.map { |step| step.operation.name.split("::").last }

  def test_a_creation_that_is_only_exposed_to_flows_is_a_counterexample_through_an_exposed_flow
    finding = written

    assert_equal [:counterexample, 281, ["WritePost"]], [finding.kind, finding.input[:text].length, called(finding)]
    assert_equal [:violation], finding.run.replay.map(&:verdict)
    assert_equal finding.run.replay.last.message, finding.message
    assert_match(/Write broke the rule "a post is short"/, finding.message)
  end

  # CheckAccount answers n: 12345, so the run passes it, and Z3, which is free to choose n, has another.
  def test_the_message_has_what_the_run_passed_for_a_field_that_an_earlier_part_answers
    finding = written(order: %i[check write], fails: true, answered: 12_345)

    assert_equal [:counterexample, %w[Open WritePost]], [finding.kind, called(finding)]
    assert_match(/Write raised RuntimeError: no room for 12345\./, finding.message)
  end

  # Both rules break, and production raises for the first: the run is filed there, and not under the second.
  def test_a_run_that_breaks_another_rule_first_is_filed_under_that_rule
    first, second = ["a post is marked", "a post is short"].map { |rule| written(rule:, marked: true) }

    assert_equal :counterexample, first.kind
    assert_match(/broke the rule "a post is marked"/, first.message)
    assert_equal [:unconfirmed, nil], [second.kind, second.run]
  end

  def test_the_run_creates_first_what_an_earlier_part_needs
    finding = written(order: %i[check write])

    assert_equal [:counterexample, %w[Open WritePost]], [finding.kind, called(finding)]
    assert_equal %i[accepted violation], finding.run.replay.map(&:verdict)
  end

  def test_a_flow_that_refuses_the_input_before_the_creation_gives_no_run
    finding = written(order: %i[check write], check: proc { |_account, input| input.text.length <= 280 })

    assert_equal [:unconfirmed, nil], [finding.kind, finding.run]
    assert_match(/isn't exposed, so the search only calls it inside a flow/, finding.message)
    refute_match(/pinky\.yml/, finding.message) # the flow ran: the bounds aren't too short
  end

  # Three aggregates have to exist first, so a run has 4 steps.
  def test_bounds_too_short_for_any_flow_to_run_are_said_with_the_steps_it_needs
    short, long = [2, 4].map { |steps| written(steps:, order: %i[check write], also: %w[Topic Place]) }

    assert_equal :unconfirmed, short.kind
    assert_match(/WritePost has it as a part, but the search accepted no run of it within 2 steps\. It needs at least 4 steps\./, short.message)
    assert_match(/^Next: to find a run, raise steps: in pinky\.yml\./, short.message)
    assert_equal [:counterexample, 4], [long.kind, long.run.size]
  end

  # The broken rule raises at once, so a part that comes later is never asked.
  def test_a_part_after_the_creation_never_gets_to_refuse
    finding = written(check: proc { |_account, _input| false })

    assert_equal [:counterexample, ["WritePost"]], [finding.kind, called(finding)]
    assert_equal [:violation], finding.run.replay.map(&:verdict)
  end

  def test_a_creation_that_is_exposed_too_has_a_run_that_calls_it
    finding = written(shown: %i[write write_post])

    assert_equal [:counterexample, ["Write"]], [finding.kind, called(finding)]
  end

  def test_a_creation_that_no_exposed_flow_reaches_is_unconfirmed
    assert_equal :unconfirmed, written(shown: []).kind
  end

  def words(state, input) = Proof::Words.new(state, input)
  def nobody(number) = Pinky::Internal.id(Pinky::Aggregate, "no. #{number}")

  def test_the_words_of_a_finding_are_for_a_person
    post = Posts.const_get(:Post).new(text: "a" * 41, author: nobody(0), edits: 2)

    assert_equal "#<ProofTest::Posts::Post text: \"#{"a" * 40}\"… (41 characters), author: an id that names no aggregate, edits: 2>",
                 words(post, {}).state
    assert_equal ["nothing", "{}", "{text: \"#{"a" * 40}\"}"], [words(nil, {}).state, words(nil, {}).input, words(nil, { text: "a" * 40 }).input]
  end

  def test_the_words_of_a_text_in_any_encoding
    ["\xFF".b * 41, ("é" * 41).encode("UTF-16LE")].each do |text|
      assert_match(/… \(41 characters\)}\z/, words(nil, { text: }).input)
    end
  end

  # The app's own copy code runs in no state that Pinky makes, so the next step finds no trace of it.
  def test_an_aggregates_own_dup_changes_no_state
    mod = bank(guard: nil, exposes: %i[open deposit], more: proc {
      define_method(:dup) { super().tap { |copy| copy.instance_variable_set(:@copied, true) } }
    })
    mod.const_get(:Account).invariant("never copied") { |a| !a.instance_variable_get(:@copied) }

    assert claim(mod, "never copied").proved?
    mod.open => { value: { account_id: } }
    assert_predicate mod.deposit(account_id:, amount: 1), :ok?
  end

  # A rule such as "nobody follows themself" depends on it.
  def test_the_words_tell_two_unknown_ids_apart
    assert_equal "{a: an id that names no aggregate (A), b: an id that names no aggregate (B), c: an id that names no aggregate (A)}",
                 words(nil, { a: nobody(0), b: nobody(7), c: nobody(0) }).input
  end

  # A balance that a deposit takes past its limit, beside a guard that lets a withdrawal take more than there is.
  def self.capped(guard: proc { |a, i| i.amount <= a.balance + 1 }, second: true)
    Module.new do
      extend Pinky::Module
      opened = const_set(:Opened, Class.new(Pinky::Event))
      moved = const_set(:Moved, Class.new(Pinky::Event) { field :amount, Integer })
      account = const_set(:Account, Class.new(Pinky::Aggregate) {
        field :balance, Integer, max: 100
        invariant("the balance is never negative", &proc { |a| a.balance >= 0 })
        invariant("the balance is a number", &proc { |a| a.balance == a.balance }) if second
        evolve do
          creates(opened) { |_| new(balance: 0) }
          on(moved) { |a, event| a.with(balance: a.balance + event.amount) }
        end
      })
      const_set(:Open, Class.new(Pinky::Operation) {
        creates account
        emits opened
        define_method(:decide) { |_input| [opened.new] }
      })
      const_set(:Deposit, Class.new(Pinky::Operation) {
        changes account
        emits moved
        input { field :amount, Integer, min: 1, max: 100 }
        define_method(:decide) { |_account, input| [moved.new(amount: input.amount)] }
      })
      const_set(:Withdraw, Class.new(Pinky::Operation) {
        changes account
        emits moved
        input { field :amount, Integer, min: 1, max: 100 }
        requires("the account holds the amount", refusal: :too_much, &guard)
        define_method(:decide) { |_account, input| [moved.new(amount: -input.amount)] }
      })
      exposes :open, :deposit, :withdraw
    end
  end

  # One finding about the operation, and the rules are judged on the states that can be built (#125).
  def test_a_state_past_a_limit_is_one_finding_about_the_operation
    claims = claims(self.class.capped)
    limits, rules = claims.partition { |claim| claim.rule.is_a?(Proof::Limit) }

    assert_equal ["Deposit"], limits.map { |claim| claim.on.name.split("::").last }
    refute limits.first.proved?
    finding, *others = findings(limits.first)
    assert_empty others
    assert_equal [:past_limit, :balance], [finding.kind, finding.field]
    assert_equal :error, finding.run.replay.last.verdict
    assert_operator finding.state.balance + finding.input[:amount], :>, 100
    assert_match(/takes balance past its limit: .*\nThis happens from .*\nNext: refuse this call with a guard, or raise the limit of balance\.\z/,
                 finding.message)
    assert_equal ["the balance is a number"], rules.select(&:proved?).map { |claim| claim.rule.sentence }
    # No rule's level covers it, so it fails the check by itself.
    levels = Proof.run(self.class.capped(guard: proc { |a, i| i.amount <= a.balance }, second: false)).levels
    assert levels.rules.all?(&:pass?), levels.rules.flat_map(&:problems).join
    refute_predicate levels, :pass?
    assert_equal ["Deposit"], levels.overflows.map { |overflow| overflow.on.name.split("::").last }
    assert_equal [:counterexample], findings(rules.first).map(&:kind)
  end

  # The counter of a version, at its largest: no run gets there within the search's steps.
  def test_a_counter_at_its_limit_is_one_unreached_finding
    mod = Module.new do
      extend Pinky::Module
      made = const_set(:Made, Class.new(Pinky::Event))
      reset = const_set(:WasReset, Class.new(Pinky::Event))
      printer = const_set(:Printer, Class.new(Pinky::Aggregate) {
        field :epoch, Integer, min: 1, max: 1000
        invariant("the epoch is at least 1") { |p| p.epoch >= 1 }
        invariant("the epoch is positive") { |p| p.epoch.positive? }
        evolve do
          creates(made) { |_| new(epoch: 1) }
          on(reset) { |p, _| p.with(epoch: p.epoch + 1) }
        end
      })
      const_set(:Make, Class.new(Pinky::Operation) { creates printer; emits made; define_method(:decide) { |_| [made.new] } })
      const_set(:Reset, Class.new(Pinky::Operation) { changes printer; emits reset; define_method(:decide) { |_, _| [reset.new] } })
      exposes :make, :reset
    end
    claims = claims(mod)

    assert_equal [true, true, false], claims.map(&:proved?)
    finding, *others = findings(claims.last)
    assert_empty others
    assert_equal [:past_limit, :epoch, nil, 1000], [finding.kind, finding.field, finding.run, finding.state.epoch]
    assert_match(/^Next: if a run can, refuse this call with a guard, or raise the limit of epoch, or search further/, finding.message)
  end

  # What `evolve` puts into words is lost to the prover, which then takes it for a text of 16 characters. That must not
  # pass for a limit, and hide the rule that really breaks (#125).
  def test_a_limit_that_only_a_lost_value_passes_hides_no_rule
    mod = Module.new do
      extend Pinky::Module
      opened = const_set(:Opened, Class.new(Pinky::Event))
      placed = const_set(:Placed, Class.new(Pinky::Event) { field :cents, Integer })
      order = const_set(:Order, Class.new(Pinky::Aggregate) {
        field :cents, Integer, min: 0
        field :width, Integer, min: 0, max: 12
        field :approved, Integer, min: 0, max: 1
        evolve do
          creates(opened) { |_| new(cents: 0, width: 1, approved: 0) }
          on(placed) { |o, e| o.with(cents: e.cents, width: e.cents.to_s.length) }
        end
      })
      const_set(:Open, Class.new(Pinky::Operation) { creates order; emits opened; define_method(:decide) { |_| [opened.new] } })
      const_set(:Place, Class.new(Pinky::Operation) {
        changes order
        emits placed
        input { field :cents, Integer, min: 1 }
        requires("a bulk order is large", refusal: :not_bulk) { |_, i| i.cents > 500_000 }
        ensures("a bulk order is approved") { |_, after, _| after.approved == 1 }
        define_method(:decide) { |_, input| [placed.new(cents: input.cents)] }
      })
      exposes :open, :place
    end
    claims = claims(mod)
    rule = claims.find { |claim| claim.rule.sentence == "a bulk order is approved" }

    refute rule.proved?
    assert_equal [:counterexample], findings(rule).map(&:kind)
  end

  # Z3 passes a limit with a value that an earlier part of the flow answers otherwise. The run it gives breaks the rule, so
  # the finding stays the rule's, whatever level the app accepts (#125).
  def test_a_run_through_a_flow_that_breaks_a_rule_is_no_limit
    stocks = Module.new do
      extend Pinky::Module
      exposes :stock
      exposes :check_shelf, to: :flows
      stocked = const_set(:Stocked, Class.new(Pinky::Event))
      shelf = const_set(:Shelf, Class.new(Pinky::Aggregate) {
        field :boxes, Integer, min: 0
        evolve { creates(stocked) { |_| new(boxes: 4) } }
      })
      const_set(:Stock, Class.new(Pinky::Operation) { creates shelf; emits stocked; define_method(:decide) { |_| [stocked.new] } })
      const_set(:CheckShelf, Class.new(Pinky::Operation) { reads shelf; answers :boxes })
    end
    Object.const_set(:ProofStocks, stocks)
    orders = Module.new do
      extend Pinky::Module
      exposes :place_order
      exposes :place, to: :flows
      placed = const_set(:Placed, Class.new(Pinky::Event) { field :quantity, Integer; field :boxes, Integer })
      order = const_set(:Order, Class.new(Pinky::Aggregate) {
        field :quantity, Integer, min: 1
        field :left, Integer, min: 0
        invariant("boxes are left in pairs", accept: :runtime, because: "checked by hand") { |o| o.left.even? }
        evolve { creates(placed) { |e| new(quantity: e.quantity, left: e.boxes - e.quantity) } }
      })
      place = const_set(:Place, Class.new(Pinky::Operation) {
        creates order
        emits placed
        input { field :quantity, Integer; field :boxes, Integer, min: 0 }
        requires("an order is of 3 boxes or more", refusal: :too_small) { |i| i.quantity >= 3 }
        define_method(:decide) { |i| [placed.new(quantity: i.quantity, boxes: i.boxes)] }
      })
      const_set(:PlaceOrder, Class.new(Pinky::Flow) { part stocks.const_get(:CheckShelf); part place })
    end
    Object.const_set(:ProofOrders, orders)
    result = Proof.run(stocks, orders)
    rule = result.claims.find { |claim| claim.rule.sentence == "boxes are left in pairs" }

    assert_equal [:counterexample], findings(rule).map(&:kind)
    refute result.levels.rules.find { |one| one.rule.equal?(rule.rule) }.pass?
  ensure
    %i[ProofStocks ProofOrders].each { |name| Object.send(:remove_const, name) if Object.const_defined?(name) }
  end

  # A door that only opens when shut. The machine refuses it in the other status, so that one isn't walked (#125).
  def self.gate(more: proc {})
    Module.new do
      extend Pinky::Module
      built = const_set(:Built, Class.new(Pinky::Event))
      opened = const_set(:Opened, Class.new(Pinky::Event))
      door = const_set(:Door, Class.new(Pinky::Aggregate) {
        field :openings, Integer, min: 0
        invariant("a door that is shut was never opened") { |d| d.status == :open || d.openings == 0 }
        machine :status, refusal: :not_shut do
          on built, to: :shut
          on opened, from: :shut, to: :open
        end
        evolve do
          creates(built) { |_| new(openings: 0) }
          on(opened) { |d, _| d.with(openings: d.openings + 1) }
        end
        class_exec(&more)
      })
      const_set(:Build, Class.new(Pinky::Operation) { creates door; emits built; define_method(:decide) { |_| [built.new] } })
      const_set(:Open, Class.new(Pinky::Operation) { changes door; emits opened; define_method(:decide) { |_, _| [opened.new] } })
      exposes :build, :open
    end
  end

  def test_a_status_the_machine_refuses_is_not_walked
    walked = lambda do |mod|
      claim = claim(mod, "a door that is shut was never opened")
      assert claim.proved?
      claim.steps.find { |step| step.operation.name.end_with?("::Open") }.paths
    end
    # With a reader of its own, the app says which status a state has, so the proof asks in every one.
    own = self.class.gate(more: proc {
      remove_method(:status)
      define_method(:status) { instance_variable_get(:@status) }
    })

    assert_operator walked.call(self.class.gate), :<, walked.call(own)
  end

  def test_without_an_operation_that_creates_nothing_is_proved
    mod = Module.new do
      extend Pinky::Module
      made = const_set(:Made, Class.new(Pinky::Event))
      const_set(:Lonely, Class.new(Pinky::Aggregate) {
        field :size, Integer
        invariant("it has a size") { |l| l.size >= 0 }
        evolve { creates(made) { |_| new(size: 0) } }
      })
    end
    claim = claim(mod, "it has a size")

    refute claim.proved?
    assert_equal [Proof::NoCreation], gaps(claim).map(&:class)
  end

  def test_code_that_fails_is_a_finding
    finding = findings(claim(bank(decide: proc { |_a, i| raise "no" if i.amount == 40; [] }))).first

    assert_equal [:unconfirmed, { amount: 40 }], [finding.kind, finding.input]
    assert_match(/raised RuntimeError: no/, finding.message)
  end

  # An `exit` in the app's code must neither end the check nor pass for an answer.
  def test_code_that_ends_the_program_is_a_finding
    finding = findings(claim(bank(decide: proc { |_a, i| i.amount == 40 ? exit(0) : [] }))).first

    assert_equal [:unconfirmed, { amount: 40 }], [finding.kind, finding.input]
    assert_match(/raised SystemExit/, finding.message)
  end

  def test_an_invariant_that_fails_in_any_way_is_a_finding
    mod = bank(more: proc { invariant("odd") { |a| a.balance == 77 ? raise(NotImplementedError, "todo") : true } })

    assert claim(mod).proved?
    assert_includes findings(claim(mod, "odd")).first.message, "raised NotImplementedError: todo"
  end

  # Its constructor takes other names than its fields, or bends them: nothing says which states it can have.
  def test_an_aggregate_with_a_constructor_of_its_own_is_not_proved
    [
      proc { define_method(:initialize) { |cash: 0, balance: cash| super(balance:) } },
      proc { define_method(:initialize) { |raw: false, balance: 0| super(balance: raw ? balance : balance.clamp(0, 9)) } },
      proc { define_singleton_method(:new) { |**fields| super(**fields) } },
      proc { define_singleton_method(:allocate) { super() } },
      proc { define_method(:initialize_copy) { |other| super(other) } }
    ].each { |own| refute_proved claim(bank(more: own)), "so the prover doesn't know which states it can have" }
  end

  # `exit!` ends a process at once, so in the test the check runs in another one.
  def test_code_that_ends_the_process_does_not_end_the_check
    code = <<~RUBY
      require "pinky/internal/proof"
      module Shop
        extend Pinky::Module
        exposes :open
        class Opened < Pinky::Event; end
        class Till < Pinky::Aggregate
          field :total, Integer
          invariant("empty") { |till| till.total == 0 }
          evolve { creates(Opened) { |_| new(total: 0) } }
        end
        class Open < Pinky::Operation
          creates Till
          emits Opened
          def decide(_input) = exit!(0)
        end
      end
      puts Pinky::Internal::Proof.run(Shop).claims.map(&:proved?).inspect
    RUBY
    out, = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-e", code)
    assert_equal "[false]\n", out
  end

  # The rule is slow only while the prover walks through it, so the limit runs out there. It once passed for an error of the
  # rule: the limit was lost, and the state counted as impossible.
  def test_a_time_limit_around_the_check_is_never_taken_for_an_error_of_the_code
    slow = bank(more: proc {
      invariant("slow") do |_|
        sleep(1) if caller.any? { |line| line.include?("prover/exploration.rb") }
        true
      end
    })

    assert_raises(Timeout::Error) { Timeout.timeout(0.5) { claims(slow) } }
  end

  def test_code_cannot_hide_that_it_ends_the_process
    refute_proved claim(bank(decide: proc { |_a, i|
      begin
        exit!(5) if i.amount == 40
      rescue Exception
        nil
      end
      []
    })), "it ends the program"
  end

  # Whatever makes a state, it has its fields and nothing else, and each one fits. The proof assumes it of every state.
  def test_a_changed_copy_with_more_than_its_fields_is_a_finding
    mod = bank(more: proc { attr_accessor :last })
    account = mod.const_get(:Account)
    odd = Class.new(Pinky::Event)
    mod.const_set(:Odd, odd)
    account.evolve { on(odd) { |a, _| a.dup.tap { |copy| copy.last = 7 } } }
    mod.const_set(:Mark, Class.new(Pinky::Operation) { changes account; emits odd; define_method(:decide) { |_a, _i| [odd.new] } })

    refute claim(mod).proved?
    assert_includes findings(claim(mod)).last.message, "last isn't a field"
  end

  class Halt < Exception; end

  def test_any_error_of_the_code_is_a_finding
    [Halt, SecurityError].each do |error|
      [1, 40].each do |amount|
        claim = claim(bank(decide: proc { |_a, i| i.amount == amount ? raise(error, "x") : [] }))
        assert_includes findings(claim).first.message, "x"
      end
    end
  end

  # An operation of another module can act on this one's aggregate. Ruby loads it only when something names it, and that
  # can define a further module.
  def test_what_is_not_loaded_yet_is_loaded
    Dir.mktmpdir do |folder|
      File.write("#{folder}/late.rb", "module ProofTest::Late\n  extend Pinky::Module\n  autoload :Drain, '#{folder}/drain.rb'\nend\nclass ProofTest::Early::Extra; end\n")
      File.write("#{folder}/drain.rb", <<~RUBY)
        class ProofTest::Late::Drain < Pinky::Operation
          changes ProofTest::DRAINED.const_get(:Account)
          emits ProofTest::DRAINED.const_get(:Moved)
          def decide(_account, _input) = [ProofTest::DRAINED.const_get(:Moved).new(amount: -1)]
        end
      RUBY
      self.class.const_set(:DRAINED, bank)
      self.class.const_set(:Early, Module.new { extend Pinky::Module; autoload :Extra, "#{folder}/late.rb" })

      refute claim(self.class.const_get(:DRAINED)).proved?
    end
  end

  def test_a_constant_that_was_removed_is_not_looked_for
    mod = bank
    mod.const_set(:Gone, Class.new(Pinky::Event))
    mod.__send__(:remove_const, :Gone)

    assert claim(mod).proved?
  end

  # chirp's first rule: a post has at most 280 characters.
  module Posts
    extend Pinky::Module
    exposes :write, :edit

    class Written < Pinky::Event
      field :text, String
      field :author, Pinky::Id
    end

    class Edited < Pinky::Event
      field :text, String
    end

    class Post < Pinky::Aggregate
      field :text, String
      field :author, Pinky::Id
      field :edits, Integer, min: 0
      invariant("a post has 1 to 280 characters") { |post| !post.text.empty? && post.text.length <= 280 }
      invariant("a post is never about spam") { |post| !post.text.include?("spam") }

      evolve do
        creates(Written) { |event| new(text: event.text, author: event.author, edits: 0) }
        on(Edited) { |post, event| post.with(text: event.text, edits: post.edits + 1) }
      end
    end

    class Write < Pinky::Operation
      creates Post
      emits Written
      input do
        field :text, String
        field :author, Pinky::Id
      end
      requires("the text fits", refusal: :too_long) { |input| input.text.size.between?(1, 280) }
      def decide(input) = [Written.new(text: input.text, author: input.author)]
    end

    class Edit < Pinky::Operation
      changes Post
      emits Edited
      input { field :text, String }
      requires("the text isn't blank", refusal: :blank) { |_post, input| !input.text.empty? }
      requires("the text is not too long", refusal: :too_long) { |_post, input| input.text.length <= 281 }
      ensures("the author stays") { |before, after, _input| before.author == after.author }
      def decide(_post, input) = [Edited.new(text: input.text)]
    end
  end

  def test_the_length_of_a_text_is_followed
    write, edit = claim(Posts, "a post has 1 to 280 characters").steps

    assert write.proved?
    assert_equal ["a" * 281], edit.findings.map { |finding| finding.input[:text] }
    assert_equal [:counterexample], edit.findings.map(&:kind)
    assert_equal :violation, edit.findings.first.run.replay.last.verdict
  end

  # tickoff's rules, written as a beginner writes them (#82): 0 of its 6 were proved. `title` and `delete` replace the
  # guards that a test is about.
  def self.todo(title: proc { |_task, i| i.title.strip != "" }, delete: proc { |project| project.kind != "inbox" })
    Module.new do
      extend Pinky::Module
      exposes :start_inbox, :create_project, :rename_project, :delete_project, :add_task, :rename_task, :file_task
      made = const_set(:ProjectMade, Class.new(Pinky::Event) { field :name, String; field :kind, String })
      renamed = const_set(:ProjectRenamed, Class.new(Pinky::Event) { field :name, String })
      deleted = const_set(:ProjectDeleted, Class.new(Pinky::Event))
      added = const_set(:TaskAdded, Class.new(Pinky::Event) { field :title, String })
      retitled = const_set(:TaskRenamed, Class.new(Pinky::Event) { field :title, String })
      filed = const_set(:TaskFiled, Class.new(Pinky::Event) { field :list, String })

      project = const_set(:Project, Class.new(Pinky::Aggregate) {
        field :name, String
        field :kind, String
        field :deleted, Integer, min: 0, max: 1
        invariant("a project has a name") { |p| p.name.strip != "" }
        invariant("a project is an inbox or a list") { |p| %w[inbox list].include?(p.kind) }
        invariant("the inbox is never deleted", refusal: :inbox) { |p| !(p.kind == "inbox" && p.deleted == 1) }
        invariant("the inbox keeps its name") { |p| "inbox" != p.kind || p.name == "Inbox" }
        evolve do
          creates(made) { |event| new(name: event.name, kind: event.kind, deleted: 0) }
          on(renamed) { |p, event| p.with(name: event.name) }
          on(deleted) { |p, _| p.with(deleted: 1) }
        end
      })
      task = const_set(:Task, Class.new(Pinky::Aggregate) {
        field :title, String
        field :list, String
        invariant("a task has a title", refusal: :blank) { |t| t.title.strip != "" }
        invariant("a task is in a list that exists") { |t| t.list == "today" || t.list == "later" }
        evolve do
          creates(added) { |event| new(title: event.title, list: "today") }
          on(retitled) { |t, event| t.with(title: event.title) }
          on(filed) { |t, event| t.with(list: event.list) }
        end
      })

      const_set(:StartInbox, Class.new(Pinky::Operation) {
        creates project
        emits made
        define_method(:decide) { |_input| [made.new(name: "Inbox", kind: "inbox")] }
      })
      const_set(:CreateProject, Class.new(Pinky::Operation) {
        creates project
        emits made
        input { field :name, String }
        requires("the project has a name", refusal: :no_name) { |i| !i.name.strip.empty? }
        define_method(:decide) { |input| [made.new(name: input.name, kind: "list")] }
      })
      const_set(:RenameProject, Class.new(Pinky::Operation) {
        changes project
        emits renamed
        input { field :name, String }
        requires("the project has a name", refusal: :no_name) { |_, i| i.name.strip != "" }
        requires("it isn't the inbox", refusal: :inbox) { |p, _| p.kind != "inbox" }
        define_method(:decide) { |_project, input| [renamed.new(name: input.name)] }
      })
      const_set(:DeleteProject, Class.new(Pinky::Operation) {
        changes project
        emits deleted
        requires("it isn't the inbox", refusal: :inbox, &delete)
        define_method(:decide) { |_project, _input| [deleted.new] }
      })
      const_set(:AddTask, Class.new(Pinky::Operation) {
        creates task
        emits added
        input { field :title, String }
        requires("the task has a title", refusal: :blank) { |i| i.title.strip != "" }
        define_method(:decide) { |input| [added.new(title: input.title)] }
      })
      const_set(:RenameTask, Class.new(Pinky::Operation) {
        changes task
        emits retitled
        input { field :title, String }
        requires("the task has a title", refusal: :blank, &title)
        define_method(:decide) { |_task, input| [retitled.new(title: input.title)] }
      })
      const_set(:FileTask, Class.new(Pinky::Operation) {
        changes task
        emits filed
        input { field :list, String }
        requires("the list exists", refusal: :no_list) { |_, i| %w[today later].include?(i.list) }
        define_method(:decide) { |_task, input| [filed.new(list: input.list)] }
      })
    end
  end
  TODO = todo

  def test_the_rules_of_a_beginner_are_proved_as_written
    all = claims(TODO)

    assert_equal [6, []], [all.size, all.reject(&:proved?).map { |claim| claim.rule.sentence }]
  end

  def test_a_text_guard_that_is_too_weak_gives_a_counterexample
    {
      { delete: proc { |project| project.kind != "Inbox" } } => ["the inbox is never deleted", {}],
      { title: proc { |_, i| !i.title.empty? } } => ["a task has a title", { title: " " }],
      { title: proc { |_, i| i.title.strip != "" || i.title == "\t\t" } } => ["a task has a title", { title: "\t\t" }]
    }.each do |guards, (sentence, input)|
      claim = claim(self.class.todo(**guards), sentence)
      finding = findings(claim).first # The search gives no "later", so from there it is unconfirmed.

      refute claim.proved?
      assert_equal [:counterexample, input], [finding.kind, finding.input]
      assert_equal :violation, finding.run.replay.last.verdict
    end
  end

  # storefront's "an item has a name" (#135). `guard` is the one the operation has.
  def self.named(guard)
    Module.new do
      extend Pinky::Module
      exposes :add_item
      added = const_set(:ItemAdded, Class.new(Pinky::Event) { field :name, String })
      item = const_set(:Item, Class.new(Pinky::Aggregate) {
        field :name, String
        invariant("an item has a name") { |i| !i.name.match?(/\A[[:space:]]*\z/) }
        evolve { creates(added) { |event| new(name: event.name) } }
      })
      const_set(:AddItem, Class.new(Pinky::Operation) {
        creates item
        emits added
        input { field :name, String }
        requires("the item has a name", refusal: :no_name, &guard)
        define_method(:decide) { |input| [added.new(name: input.name)] }
      })
    end
  end

  def test_a_name_of_unicode_spaces_is_refused_and_the_rule_is_proved
    claim = claim(self.class.named(proc { |i| !i.name.match?(/\A[[:space:]]*\z/) }), "an item has a name")

    assert_predicate claim, :proved?
  end

  # `strip` leaves a no-break space, and takes the NUL, which the pattern doesn't count: neither is the other.
  def test_a_guard_with_strip_lets_a_name_of_no_break_spaces_pass
    finding = findings(claim(self.class.named(proc { |i| !i.name.strip.empty? }), "an item has a name")).first

    assert_equal :counterexample, finding.kind
    assert_match(/\A[[:space:]]+\z/, finding.input[:name])
    assert_equal :violation, finding.run.replay.last.verdict
  end

  # A pattern whose `timeout` isn't Regexp's: String#match? never calls it, so the proof must not either.
  class ImportPattern < Regexp
    include Timeout
  end

  def test_a_pattern_with_a_timeout_of_its_own_is_matched_as_ruby_matches_it
    pattern = ImportPattern.new('\A[[:space:]]*\z')
    [->(text) { text }, ->(text) { text.strip }].each do |of|
      flag = lambda do |text|
        next 0 if text.empty?

        of.call(text).match?(pattern) ? 1 : 0
      rescue StandardError
        0
      end
      claim = claim(flagged(flag), "no flagged records")

      refute claim.proved?
      assert_equal :violation, findings(claim).first.run.replay.last.verdict
    end
  end

  def flagged(flag)
    Module.new do
      extend Pinky::Module
      exposes :write
      written = const_set(:Written, Class.new(Pinky::Event) { field :flag, Integer })
      note = const_set(:Note, Class.new(Pinky::Aggregate) {
        field :flag, Integer
        invariant("no flagged records") { |n| n.flag == 0 }
        evolve { creates(written) { |event| new(flag: event.flag) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) {
        creates note
        emits written
        input { field :text, String }
        define_method(:decide) { |input| [written.new(flag: flag.call(input.text))] }
      })
    end
  end

  # tickoff's way: the title is trimmed before it is stored, and the check asks what will be stored.
  module Trimmed
    extend Pinky::Module
    exposes :add, :rename

    class Added < Pinky::Event
      field :title, String
    end

    class Renamed < Pinky::Event
      field :title, String
    end

    class Task < Pinky::Aggregate
      field :title, String
      invariant("a task has a title") { |task| !task.title.match?(/\A[[:space:]]*\z/) }
      evolve do
        creates(Added) { |event| new(title: event.title) }
        on(Renamed) { |task, event| task.with(title: event.title) }
      end
    end

    class Add < Pinky::Operation
      creates Task
      emits Added
      input { field :title, String }
      requires("the task has a title", refusal: :blank) { |input| !input.title.strip.match?(/\A[[:space:]]*\z/) }
      def decide(input) = [Added.new(title: input.title.strip)]
    end

    class Rename < Pinky::Operation
      changes Task
      emits Renamed
      input { field :title, String }
      requires("the task has a title", refusal: :blank) { |_, input| !input.title.strip.match?(/\A[[:space:]]*\z/) }
      def decide(_task, input) = [Renamed.new(title: input.title.strip)]
    end
  end

  def test_a_title_trimmed_before_it_is_stored_is_proved_not_blank
    assert_predicate claim(Trimmed, "a task has a title"), :proved?
    Pinky.from_empty do
      ["\u00A0", "\0\u3000", "\u2003 \0"].each { |title| refute_predicate Trimmed.add(title:), :ok?, title.dump }
    end
  end

  # The check asks about the title as it came, and the trimmed one is stored: a NUL passes the check and is stored as "".
  def test_a_check_that_disagrees_with_the_trim_is_found
    mod = self.class.todo(title: proc { |_, i| !i.title.match?(/\A[[:space:]]*\z/) })
    retitled = mod.const_get(:TaskRenamed)
    mod.const_get(:RenameTask).class_eval do
      remove_method(:decide)
      define_method(:decide) { |_task, input| [retitled.new(title: input.title.strip)] }
    end
    claim = claim(mod, "a task has a title")

    refute claim.proved?
    assert_equal "", findings(claim).first.input[:title].strip
  end

  # Each blank character doubled is listed, and two different ones still break the rule, as " \t" does.
  def test_a_finding_that_needs_two_different_blank_characters_is_played
    doubled = ["\0", "\t", "\n", "\v", "\f", "\r", " "].map { |one| one * 2 }
    rules = {
      "a blank title of two is doubled" => proc { |t| t.title.length != 2 || !t.title.strip.empty? || doubled.include?(t.title) },
      # Only a NUL with a space breaks this one.
      "a blank title of two is spaces or NULs" => proc { |t| t.title.length != 2 || !t.title.strip.empty? || t.title.match?(/\A[[:space:]]*\z/) || t.title == "\0\0" }
    }
    rules.each do |sentence, rule|
      mod = self.class.todo(title: proc { |_, i| !i.title.empty? })
      mod.const_get(:Task).invariant(sentence, &rule)
      finding = findings(claim(mod, sentence)).first

      assert_equal :counterexample, finding.kind, sentence
      assert_equal :violation, finding.run.replay.last.verdict
    end
  end

  # Only a NUL, which `strip` takes, before a space that it leaves, is blank after `strip` and in no other way.
  def test_a_finding_that_needs_spaces_that_only_strip_uncovers_is_played
    mod = self.class.todo(title: proc { |_, i| !i.title.empty? })
    mod.const_get(:Task).invariant("a title is never a space in a shell") do |t|
      !t.title.strip.match?(/\A[[:space:]]*\z/) || t.title.strip.empty? || t.title.match?(/\A[[:space:]]*\z/)
    end
    finding = findings(claim(mod, "a title is never a space in a shell")).first

    assert_equal :counterexample, finding.kind
    assert_equal "\0\u00A0", finding.input[:title]
  end

  # Every text that would play the path is one that the rule names, so nothing can be played (#130).
  module Notes
    extend Pinky::Module
    exposes :write
    ONE = ["\0", "\t", "\n", "\v", "\f", "\r", " "].freeze

    class Written < Pinky::Event
      field :text, String
    end

    class Note < Pinky::Aggregate
      field :text, String
      invariant("a one-character note says something") { |n| n.text.length != 1 || !n.text.strip.empty? || ONE.include?(n.text) }
      evolve { creates(Written) { |event| new(text: event.text) } }
    end

    class Write < Pinky::Operation
      creates Note
      emits Written
      input { field :text, String }
      def decide(input) = [Written.new(text: input.text)]
    end
  end

  def test_a_rule_that_lists_every_blank_text_of_one_character_is_no_fault_in_pinky
    claim = claim(Notes, "a one-character note says something")

    refute claim.proved?
    assert_empty findings(claim)
    assert_match(/compares a text with so many known ones.*there may be none, at .*Write\.\nNext: compare the text with fewer/m,
                 claim.steps.flat_map(&:gaps).fetch(0).message)
  end

  # The path asks only `strip`, so any text that `strip` takes will do, whatever the pattern of spaces says of it.
  def test_a_text_that_only_strip_is_asked_about_is_made_whatever_the_pattern_says
    %W[\0 \u0020].each do |listed|
      mod = self.class.todo(title: proc { |_, i| !i.title.empty? })
      mod.const_get(:Task).invariant("a short title says something") { |t| t.title.length != 1 || t.title.strip != "" || t.title == listed }
      finding = findings(claim(mod, "a short title says something")).first

      assert_equal 1, finding.input[:title].length
      refute_equal listed, finding.input[:title]
    end
  end

  # Join is only a part of a flow, and the run has the text that the solver found.
  module Members
    extend Pinky::Module
    exposes :sign_up
    exposes :join, to: :flows

    class Joined < Pinky::Event
      field :name, String
    end

    class Member < Pinky::Aggregate
      field :name, String
      invariant("nobody is called admin") { |member| member.name != "admin" }
      evolve { creates(Joined) { |event| new(name: event.name) } }
    end

    class Join < Pinky::Operation
      creates Member
      emits Joined
      input { field :name, String }
      def decide(input) = [Joined.new(name: input.name)]
    end

    class SignUp < Pinky::Flow
      part Join
    end
  end

  def test_a_known_text_that_breaks_a_rule_through_a_flow_is_a_counterexample
    finding = findings(claim(Members, "nobody is called admin")).first

    assert_equal [:counterexample, { name: "admin" }], [finding.kind, finding.input]
    assert_equal :violation, finding.run.replay.last.verdict
  end

  # The solver leaves the text open, and the one that is made must take the same path.
  def test_a_finding_with_a_text_that_the_code_does_not_know_is_played_with_one
    known = %w[a b c]
    guard = proc { |_, i| i.title.strip != "" && !known.include?(i.title) }
    mod = self.class.todo(title: guard)
    mod.const_get(:Task).invariant("a title is known") { |t| known.include?(t.title) || t.title.length > 1 }
    finding = findings(claim(mod, "a title is known")).find { |one| one.input[:title].length == 1 }

    refute_nil finding
    refute_includes [*known, " "], finding.input[:title]
  end

  # The search reached the state, whatever its text says.
  module Drafts
    extend Pinky::Module
    exposes :start, :count

    class Started < Pinky::Event
      field :title, String
    end

    class Counted < Pinky::Event
      field :words, Integer
    end

    class Draft < Pinky::Aggregate
      field :title, String
      field :words, Integer
      invariant("never 40 words") { |draft| draft.words != 40 }

      evolve do
        creates(Started) { |event| new(title: event.title, words: 0) }
        on(Counted) { |draft, event| draft.with(words: event.words) }
      end
    end

    class Start < Pinky::Operation
      creates Draft
      emits Started
      def decide(_input) = [Started.new(title: "Draft")]
    end

    class Count < Pinky::Operation
      changes Draft
      emits Counted
      input { field :words, Integer }
      def decide(_draft, input) = [Counted.new(words: input.words)]
    end
  end

  def test_a_reached_state_with_any_text_gives_a_counterexample
    finding = findings(claim(Drafts, "never 40 words")).first

    assert_equal [:counterexample, "Draft", { words: 40 }], [finding.kind, finding.state.title, finding.input]
  end

  def test_an_id_is_followed
    assert claim(Posts, "the author stays").proved?
  end

  def test_the_characters_of_a_text_are_not
    refute_proved claim(Posts, "a post is never about spam"), "String#include? can't be translated"
  end

  # A door that is opened, closed and locked. Locking is only right when it is closed.
  def self.door(locking)
    Module.new do
      extend Pinky::Module
      exposes :hang, :close, :lock
      hung, closed, locked = %i[Hung Closed Locked].map { |name| const_set(name, Class.new(Pinky::Event)) }
      door = const_set(:Door, Class.new(Pinky::Aggregate) {
        machine :status, refusal: :wrong_status do
          on hung, to: :open
          on closed, from: :open, to: :closed
          on locked, from: :closed, to: :locked
        end
        evolve do
          creates(hung) { |_| new }
          on closed
          on locked
        end
      })
      const_set(:Hang, Class.new(Pinky::Operation) { creates door; emits hung; define_method(:decide) { |_| [hung.new] } })
      const_set(:Close, Class.new(Pinky::Operation) { changes door; emits closed; define_method(:decide) { |_, _| [closed.new] } })
      const_set(:Lock, Class.new(Pinky::Operation) {
        changes door
        emits closed, locked
        define_method(:decide) { |door, _| locking.call(door).map { |name| { closed:, locked: }.fetch(name).new } }
      })
    end
  end
  DOOR = door(proc { |door| door.status == :open ? %i[closed locked] : %i[locked] })
  BAD_DOOR = door(proc { |_door| %i[closed locked] })

  def test_a_machine_is_proved_from_every_status
    assert claims(DOOR).first.proved?

    finding = findings(claims(BAD_DOOR).first).first
    assert_equal [:counterexample, :closed], [finding.kind, finding.state.status]
    assert_match(/while the door is closed, which its machine doesn't allow/, finding.message)
  end

  def test_a_hash_that_compares_by_identity_proves_nothing
    table = { 3 => true }.compare_by_identity
    refute_proved claim(bank(guard: proc { |a, i| !table[i.amount] && i.amount <= a.balance })), "it looks something up by identity"
  end

  # Taken before the prover replaced them, they answer "no" for an unknown value.
  def test_a_comparison_kept_from_before_proves_nothing
    ["12.method(:eql?)", "Integer.method(:===)", "Integer.method(:===).to_proc", "String.method(:===)"].each do |kept|
      code = <<~RUBY
        KEPT = #{kept}
        require "pinky/internal/proof"
        p Pinky::Internal::Prover::Exploration.paths(:a) { |a| KEPT.call(a) }.map { |path| path.outcome.class }
      RUBY
      out, = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-e", code)
      assert_equal "[Pinky::Internal::Prover::NoTranslation]\n", out, kept
    end
  end

  # The names of what stands for a value must not be taken by the app's own methods.
  def test_an_app_method_of_any_name_cannot_hide_that_the_prover_is_lost
    code = <<~RUBY
      class Object; %i[walk stop write term number no_translation with].each { |name| define_method(name) { |*| 0 } }; end
      require "pinky/internal/proof"
      class Integer; def stop(max) = self > max; def walk = 1; end
      paths = Pinky::Internal::Prover::Exploration.paths(:a) { |a| a.bit_length < 3 rescue false }
      p paths.map { |path| path.outcome.class }
    RUBY
    out, = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-e", code)
    assert_equal "[Pinky::Internal::Prover::NoTranslation]\n", out
  end

  # `pp` gives every String a method, once something is printed with it. A proof doesn't depend on that.
  def test_a_method_added_beside_rubys_own_changes_no_proof
    code = <<~RUBY
      require "pinky/internal/proof"
      class Object; def fine? = true; end
      class Integer; def fine? = self != 7; end
      include Pinky::Internal::Prover
      p Exploration.paths(:a) { |a| a + 1 > a }.map { |path| path.outcome.class }
      p Exploration.paths(:a) { |a| a.fine? }.map { |path| path.outcome.class }
    RUBY
    out, = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-e", code)
    assert_equal [%w[Returned Returned], %w[NoTranslation]], out.lines.map { |line| line.scan(/\w+(?=[,\]])/) }
  end

  # printfarm's, from the review of #79: a lookup service, started before the check. It was proved, and withdrawing 7 broke
  # the rule. The balance went to -7.
  def test_a_lookup_in_a_thread_that_was_already_running_is_not_proved
    vip = { 7 => true }.compare_by_identity
    ask = Queue.new
    answer = Queue.new
    service = Thread.new { loop { answer << vip.key?(ask.pop) } }
    mod = bank(guard: proc { |a, i|
      ask << i.amount
      answer.pop || i.amount <= a.balance
    })

    refute_proved claim(mod), "it hands something to another thread, or waits for one"
    mod.open => { value: { account_id: } }
    assert_raises(Pinky::Violation) { mod.withdraw(account_id:, amount: 7) }
  ensure
    service&.kill
  end

  # In a process of its own, since the change stays.
  def test_an_app_that_changes_ruby_proves_nothing
    late = "LATE = proc { $late ||= Module.new { refine(Integer) { def -(other) = 0 } } }"
    {
      "class Integer; alias plus +; def +(other) = plus(other); end" => "Integer#+ isn't Ruby's own",
      "module Off; def <=(other) = super; end; Integer.prepend(Off)" => "Integer#<= isn't Ruby's own",
      "class String; alias long length; def length = long; end" => "String#length isn't Ruby's own",
      # Ruby calls such a proc without a word, so it is refused wherever it is.
      "HIDDEN = { 3 => 1 }.compare_by_identity.to_proc" => "turned into a proc",
      "class String; def strip = self; end" => "String#strip isn't Ruby's own",
      "class String; def valid_encoding? = true; end" => "String#valid_encoding? isn't Ruby's own",
      "module Trims; refine(String) { def strip = self }; end" => "String#strip isn't Ruby's own",
      "class Integer; undef_method :abs; end" => "Integer#abs isn't Ruby's own",
      "class Integer; def respond_to_missing?(name, all) = name == :cents || super; end" => "Integer#respond_to_missing? isn't Ruby's own",
      "class Integer; def self.===(other) = super; end" => "Integer.=== isn't Ruby's own",
      "class String; def self.===(other) = super; end" => "String.=== isn't Ruby's own",
      "class Object; def pinky_walk = 1; end" => "Integer#pinky_walk isn't Ruby's own",
      # What stands for a value would run the one of Object.
      "module Costs; refine(Object) { def cost = 0 }; refine(Integer) { def cost = self }; end" => "Integer#cost isn't Ruby's own",
      "module Refined; refine(Integer) { def -(other) = 0 }; end" => "Integer#- isn't Ruby's own",
      # Looking for refinements sends nothing to what they refine, which may have methods of its own.
      "def Integer.then(*) = nil; module Hidden; refine(Integer) { def -(other) = 0 }; end" => "Integer#- isn't Ruby's own",
      # The refinement is made while the prover looks: as it asks what the type includes, adds a method, or prepends a module.
      "#{late}; def Integer.ancestors = (LATE.call; super)" => "Integer#- isn't Ruby's own",
      "#{late}; class Module; def method_added(name) = (LATE.call if name == :cents && !equal?(Integer)); end; " \
      "class Integer; def cents = self; end" => "Integer#- isn't Ruby's own",
      "#{late}; class Module; def prepended(*) = LATE.call; end; module Extra; end; class Integer; include Extra; end" =>
        "Integer#- isn't Ruby's own",
      "class Array; alias pick select; def select(&) = pick(&).grep_v(Refinement); end; " \
      "module Dropped; refine(Integer) { def -(other) = 0 }; end" => "Integer#- isn't Ruby's own",
      "class Array; alias pick select; def select(&) = pick(&).grep_v(Refinement); end; " \
      "module Dropped; refine(Integer.singleton_class) { def ===(other) = false }; end" => "Integer>#=== isn't Ruby's own"
    }.each do |change, reason|
      %w[before after].each do |order|
        load = 'require "pinky/internal/proof"'
        code = [*(order == "before" ? [change, load] : [load, change]), <<~RUBY].join("\n")
          outcomes = Pinky::Internal::Prover::Exploration.paths(:a) { |a| a + 1 > a }.map(&:outcome)
          puts outcomes.map { |o| o.respond_to?(:reason) ? o.reason : "PROVED" }
        RUBY
        out, status = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-e", code)
        assert status.success?, out
        assert_includes out, reason, "#{change} #{order}"
        refute_includes out, "PROVED"
      end
    end
  end

  # In a process of its own too. The app's own methods don't decide which calls the watch looks at (#93).
  def test_an_app_that_changes_hash_or_symbol_hides_no_call_from_the_watch
    hidden = "%i[throw bind_call size exit! exec]"
    codes = {
      "catch(7) { throw(a, true) }" => "it uses throw",
      "Kernel.instance_method(:is_a?).bind_call(a, Integer)" => "it takes a method from a class",
      "(a..100).size" => "it asks for the size of a range",
      "exec('true')" => "it ends the program",
      "exit!(0)" => "it ends the program"
    }
    [
      "class Hash; alias has key?; def key?(key) = #{hidden}.include?(key) ? false : has(key); end",
      "class Hash; alias at []; def [](key) = #{hidden}.include?(key) ? nil : at(key); end",
      "class Symbol; alias same ===; def ===(other) = #{hidden}.include?(self) ? false : same(other); end"
    ].each do |change|
      load = 'require "pinky/internal/proof"'
      [[change, load], [load, change]].each do |start|
        code = [*start, "$stdout.sync = true", *codes.keys.map { |call| <<~RUBY }].join("\n")
          outcome = Pinky::Internal::Prover::Exploration.paths(:a) { |a| #{call} }.first.outcome
          puts outcome.respond_to?(:reason) ? outcome.reason : "PROVED"
        RUBY
        out, = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-e", code)
        lines = out.lines

        assert_equal codes.size, lines.size, "#{start.join("; ")}\n#{out}"
        codes.values.zip(lines) { |reason, line| assert_includes line, reason, start.join("; ") }
      end
    end
  end

  # Proving a flow is a later RFC's, so the gap is Pinky's.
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
      ensures("the box is empty") { |_before, after, _input| after.box.items == 0 }
    end
  end

  # Take is only exposed to flows, and takes one box too many. The search reaches it through the flow.
  module Shelves
    extend Pinky::Module
    exposes :stock, :take_two
    exposes :take, to: :flows

    class Stocked < Pinky::Event; end
    class Taken < Pinky::Event; end

    class Shelf < Pinky::Aggregate
      field :boxes, Integer
      invariant("the boxes are never negative") { |shelf| shelf.boxes >= 0 }

      evolve do
        creates(Stocked) { |_| new(boxes: 3) }
        on(Taken) { |shelf, _| shelf.with(boxes: shelf.boxes - 1) }
      end
    end

    class Stock < Pinky::Operation
      creates Shelf
      emits Stocked
      def decide(_input) = [Stocked.new]
    end

    class Take < Pinky::Operation
      changes Shelf
      emits Taken
      def decide(_shelf, _input) = [Taken.new]
    end

    class TakeTwo < Pinky::Flow
      part Take
      part Take
      ensures("a shelf keeps a box") { |_before, after, _input| after.shelf.boxes >= 2 }
    end
  end

  def test_a_rule_that_breaks_inside_a_flow_is_a_counterexample_with_its_run
    broken = findings(claim(Shelves, "a shelf keeps a box"))

    assert_equal [:counterexample], broken.map(&:kind)
    assert_equal %i[accepted violation], broken.first.run.replay.map(&:verdict)
    refute claim(Shelves, "a shelf keeps a box").proved?
  end

  def test_a_part_that_breaks_an_invariant_is_a_counterexample_with_the_flow_that_calls_it
    finding = findings(claim(FLOWING, "the balance is never negative")).first

    assert_equal [:counterexample, "Twice"], [finding.kind, finding.run.steps.last.operation.name.split("::").last]
    assert_equal %i[accepted violation], finding.run.replay.map(&:verdict)
  end
  FLOWING = bank(guard: nil, exposes: %i[open twice]).tap do |mod|
    mod.const_set(:Twice, Class.new(Pinky::Flow) { part mod.const_get(:Withdraw) })
  end

  def test_a_postcondition_of_a_flow_is_a_gap_in_pinky
    claim = claim(Pairs, "the box is empty")

    refute claim.proved?
    assert_equal [Proof::PinkyGap], gaps(claim).map(&:class)
  end

  def test_the_prover_is_not_loaded_with_pinky
    out, = Open3.capture2e(RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-e",
                           'require "pinky"; p Pinky::Internal.const_defined?(:Proof), Pinky::Internal.const_defined?(:Prover)')
    assert_equal "false\nfalse\n", out
  end
end
