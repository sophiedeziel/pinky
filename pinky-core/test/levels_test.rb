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

  # The prover can't follow bit_length, so this rule is searched at most.
  UNFOLLOWED = proc { |a| a.balance >= 0 && a.balance.bit_length < 64 }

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

  # RFC 0017, "The level says it".
  def test_a_level_reached_with_field_limits_never_reads_like_the_default_s
    bounds = Pinky::Internal::Search::BOUNDS.with(steps: 3, values: :field_limits)
    finished = level(bank(rule: UNFOLLOWED), levels: bounds)
    # One state short of the whole search: enough for every call to be accepted, in whatever order they are tried.
    stopped = level(bank(rule: UNFOLLOWED), levels: bounds.with(states: finished.search.states - 1))

    assert_equal [:searched, :searched], [finished.level, stopped.level]
    assert_equal "searched up to 3 steps, with 2 of each kind and each input with two limits tried at those limits only", finished.words
    assert_match(/\Asearched, stopped early: at 10 states, .+ with 2 of each kind and each input with two limits tried at those limits only\z/, stopped.words)
    [finished, stopped].each { |rule| refute_match(/sample values/, [rule.to_s, *rule.problems].join) }
  end

  def test_accepting_the_lower_level_with_a_reason_passes
    rule = level(bank(rule: UNFOLLOWED, accept: { accept: :searched, because: "bit_length has no translation" }))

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

  # The whole search has more than 20 states, and Withdraw is accepted well before 20.
  def test_a_search_that_stopped_early_never_reads_like_one_that_finished
    rules = levels(bank(rule: UNFOLLOWED), bounds: Pinky::Internal::Search::BOUNDS.with(states: 20))
    rule = rules.rules.first

    assert_equal :searched, rule.level
    assert_equal "searched, stopped early: at 20 states, every run of up to 3 steps of 5, with 2 of each kind " \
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
    assert_match(/protects nothing: the rule "the label is a text" .* is true whatever the state/, rule.reason)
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
    # No operation shuts a door, so no bound would help.
    assert_match(/or expose one that does\.\z/, found.vacuous.find { |v| v.what == :never_moves }.message)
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

  # The review of #26 found each of these reported above its level. Each is a module of that shape, and the level it has.

  # An invariant the prover can't follow, written first, hid two that contradict each other.
  def test_contradictory_invariants_are_found_beside_one_the_prover_cant_follow
    found = levels(bank(more: proc { invariant("the balance is short") { |a| a.balance.bit_length < 64 } }).tap do |mod|
      mod.const_get(:Account).invariant("the balance is below 0") { |a| a.balance.negative? }
    end)

    assert found.vacuous.any? { |v| v.what == :contradictory && v.evidence == :shown_impossible }
    assert(found.rules.none? { |g| %i[proved searched].include?(g.level) })
  end

  # The search names only the first rule a step breaks, and the second was called searched.
  def test_a_rule_broken_beside_an_earlier_one_is_not_searched
    rules = levels(Boxes.with { ensures("the box is tiny") { |_b, after, _i| after.box.items < 1 }
                                ensures("the box is small") { |_b, after, _i| after.box.items < 2 } }).rules

    assert_equal %i[runtime runtime], rules.map(&:level)
    assert_match(/broke this rule, beside an earlier one/, rules.last.reason)
  end

  # Two rules made from one block are equal values, and the second was missed.
  def test_rules_from_one_block_are_each_known_broken
    small = proc { |_b, after, _i| after.box.items < 2 }
    tiny = proc { |_b, after, _i| after.box.items < 1 }
    both = proc { ensures("the box is tiny", &tiny); ensures("the box is small", &small) }
    rules = levels(Boxes.with(again: both, &both)).rules

    assert_equal %i[runtime runtime runtime runtime], rules.map(&:level)
  end

  def test_a_rule_broken_alone_says_nothing_of_an_earlier_one
    rule = levels(Boxes.with { ensures("the box is small") { |_b, after, _i| after.box.items < 2 } }).rules.first

    assert_equal :runtime, rule.level
    refute_match(/beside an earlier one/, [rule.reason, *rule.problems].join)
  end

  # Broken is broken, whatever the app accepts.
  def test_a_rule_broken_beside_an_earlier_one_fails_even_at_runtime
    rule = levels(Boxes.with { ensures("the box is tiny") { |_b, after, _i| after.box.items < 1 }
                               ensures("the box is small", accept: :runtime, because: "a reason") { |_b, after, _i| after.box.items < 2 } }).rules.last

    refute rule.pass?
    assert_match(/broke this rule/, rule.problems.join)
  end

  # A read changes nothing, so its error says nothing about the aggregate's rules.
  def test_an_error_in_a_read_leaves_the_rules_searched
    mod = bank(rule: UNFOLLOWED, accept: { accept: :searched, because: "bit_length has no translation" }, exposes: %i[open deposit withdraw look])
    account = mod.const_get(:Account)
    mod.const_set(:Look, Class.new(Pinky::Operation) {
      reads account
      answers :balance
      requires("it can be read", refusal: :hidden) { |_a, _i| raise "boom" }
    })
    found = Pinky::Internal::Proof.run(mod)

    assert(found.search.findings.any? { |f| f.kind == :error })
    assert_equal [:searched, true], [found.levels.rules.first.level, found.levels.rules.first.pass?]
  end

  def test_a_flows_rule_that_raises_is_not_searched
    rule = levels(Boxes.with { ensures("the box is small") { |_b, after, _i| raise "boom" if after.box.items == 2; after.box.items < 3 } }).rules.first

    assert_equal [:runtime, false], [rule.level, rule.pass?]
    assert_match(/ended in an error/, rule.reason)
  end

  # The proof's own search tries 1, and the one the levels are judged on, with field limits only, tries 0 and 2.
  def test_a_run_that_goes_wrong_is_told_in_the_words_of_the_search_that_had_it
    limits = Pinky::Internal::Search::BOUNDS.with(values: :field_limits)
    { 1 => /a few sample values per field/, 2 => /tried at those limits only/ }.each do |items, words|
      raising = Boxes.with { ensures("the box is small") { |_b, after, _i| after.box.items == items ? raise("boom") : true } }
      broken = Boxes.with { 2.times { |n| ensures("rule #{n}") { |_b, after, _i| after.box.items != items } } }

      assert_match(words, levels(raising, levels: limits).rules.last.reason[/ended in an error.*/])
      assert_match(words, levels(broken, levels: limits).rules.last.reason[/broke this rule, beside.*/])
    end
  end

  def test_a_flows_rule_that_is_always_true_says_pinky_cant_tell
    rule = levels(Boxes.with { ensures("nothing at all") { |_b, _a, _i| true } }).rules.first

    assert_equal :searched, rule.level
    assert_match(/may be vacuous. This is a gap in Pinky too/, rule.reason)
  end

  # Boxes of 0 to 2 items, opened only by a flow, whose rules the block writes.
  module Boxes
    def self.with(again: nil, &rules)
      @count = (@count || 0) + 1
      LevelsTest.const_set(:"Boxes#{@count}", Module.new do
        extend Pinky::Module
        exposes :open_two, *(:open_again if again)
        opened = const_set(:Opened, Class.new(Pinky::Event) { field :items, Integer })
        box = const_set(:Box, Class.new(Pinky::Aggregate) {
          field :items, Integer
          evolve { creates(opened) { |e| new(items: e.items) } }
        })
        open = const_set(:Open, Class.new(Pinky::Operation) {
          creates box
          emits opened
          input { field :items, Integer, min: 0, max: 2 }
          define_method(:decide) { |i| [opened.new(items: i.items)] }
        })
        const_set(:OpenTwo, Class.new(Pinky::Flow) { part open; class_exec(&rules) })
        const_set(:OpenAgain, Class.new(Pinky::Flow) { part open; class_exec(&again) }) if again
      end)
    end
  end

  # No state that the invariants allow is in the status Paint starts from, and Paint has no written guard.
  def test_an_operation_that_starts_from_no_allowed_state_proves_nothing
    rule = levels(PAINTED).rules.find { |g| g.sentence == "painting keeps the width" }

    assert_equal :runtime, rule.level
    assert_match(/no call of .*Paint starts from a state that the invariants allow/, rule.reason)
  end

  module Painted
    extend Pinky::Module
    exposes :build, :paint

    class Built < Pinky::Event; end
    class Closed < Pinky::Event; end
    class Painted < Pinky::Event; end

    class Door < Pinky::Aggregate
      field :width, Integer
      machine :status, refusal: :closed do
        on Built, to: :open
        on Closed, from: :open, to: :closed
        on Painted, from: :closed
      end
      invariant("a door is never closed") { |d| d.status != :closed }
      evolve do
        creates(Built) { |_| new(width: 1) }
        on Closed
        on(Painted) { |d, _| d.with(width: 0) }
      end
    end

    class Build < Pinky::Operation
      creates Door
      emits Built
      def decide(_input) = [Built.new]
    end

    class Paint < Pinky::Operation
      changes Door
      emits Painted
      ensures("painting keeps the width") { |before, after, _input| after.width == before.width }
      def decide(_door, _input) = [Painted.new]
    end
  end
  PAINTED = Painted

  # The only creation never passes its guard, so no account exists and its rule holds of nothing.
  def test_the_rules_of_an_aggregate_no_creation_can_make_prove_nothing
    mod = bank
    mod.const_get(:Open).requires("never", refusal: :closed) { |_input| false }
    rule = level(mod)

    assert_equal :runtime, rule.level
    assert_match(/shown impossible: no call of .*Open gets past "never"/, rule.reason)
  end

  # A flow that builds a door and closes it passes through open.
  def test_a_status_passed_through_inside_a_flow_is_reached
    found = levels(THROUGH)

    assert_empty found.vacuous.select { |v| v.what == :never_reached }
  end

  module Through
    extend Pinky::Module
    exposes :build_and_close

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

    class Close < Pinky::Operation
      changes Door
      emits Shut
      def decide(_door, _input) = [Shut.new]
    end

    class BuildAndClose < Pinky::Flow
      part Build
      part Close
    end
  end
  THROUGH = Through

  # chirp's 280: the search's texts are "" and "a", so no run sees the guard refuse, and the solver shows that it can.
  def test_a_guard_that_keeps_a_rule_is_not_never_seen
    found = levels(POSTS)

    assert_empty found.vacuous.select { |v| v.what == :never_refuses }
    assert_equal [:proved], found.rules.map(&:level)
  end

  module Posts
    extend Pinky::Module
    exposes :write

    class Written < Pinky::Event
      field :body, String
    end

    class Post < Pinky::Aggregate
      field :body, String
      invariant("a post is at most 280 characters", refusal: :too_long) { |p| p.body.length <= 280 }
      evolve { creates(Written) { |e| new(body: e.body) } }
    end

    class Write < Pinky::Operation
      creates Post
      emits Written
      input { field :body, String }
      requires("the post is at most 280 characters", refusal: :too_long, next: "Shorten it.") { |i| i.body.length <= 280 }
      def decide(input) = [Written.new(body: input.body)]
    end
  end
  POSTS = Posts

  # The guard refuses only states that an invariant the prover can't follow excludes, so it can't refuse.
  def test_a_guard_that_only_a_left_out_invariant_makes_dead_is_still_never_seen
    mod = bank(rule: UNFOLLOWED, guard: proc { |a, _i| a.balance >= 0 })

    assert(levels(mod).vacuous.any? { |v| v.what == :never_refuses })
  end

  # RFC 0017, "A finding names `values:`": the guard refuses 2 alone, which field limits leave out. It works, so the app
  # must not be told only to remove it.
  def test_a_never_seen_finding_with_field_limits_names_values
    mod = bank(exposes: %i[open deposit withdraw gift])
    account = mod.const_get(:Account)
    moved = mod.const_get(:Moved)
    mod.const_set(:Gift, Class.new(Pinky::Operation) {
      changes account
      emits moved
      input { field :amount, Integer, min: 1, max: 3 }
      requires("the gift isn't 2", refusal: :two, next: "Give 1 or 3.") { |_a, i| i.amount != 2 }
      define_method(:decide) { |_account, input| [moved.new(amount: input.amount)] }
    })
    silent = lambda do |**bounds|
      levels(mod, levels: Pinky::Internal::Search::BOUNDS.with(steps: 2, **bounds)).vacuous.find { |v| v.what == :never_refuses && v.on == mod.const_get(:Gift) }
    end

    assert_nil silent.call
    assert_match(/\nNext: set values: field_limits_and_samples for this module in pinky\.yml, .+ Otherwise, if it protects a rule/,
                 silent.call(values: :field_limits).message)
  end

  # A creation given no id is tried at once with every value the search has: no bound would change that.
  def test_a_creation_never_accepted_names_no_bound
    mod = bank(exposes: %i[open deposit withdraw import])
    account = mod.const_get(:Account)
    mod.const_set(:Import, Class.new(Pinky::Operation) {
      creates account
      emits mod.const_get(:Opened)
      input { field :code, Integer }
      requires("the code is 500", refusal: :bad_code, next: "Ask for it.") { |i| i.code == 500 }
      define_method(:decide) { |_input| [mod.const_get(:Opened).new(label: "b")] }
    })
    message = levels(mod).vacuous.find { |v| v.what == :never_accepted }.message

    assert_match(/no higher bound would give it others/, message)
    refute_match(/raise (per_kind|steps)/, message)
  end

  # tickoff's attachments (#143): the search tries "" and "a", so no file is ever attached, and one guard is the cause of
  # every finding about it.
  def attachments(guard: proc { |i| %w[text/plain image/png].include?(i.type) }, more: proc {}, exposes: %i[attach rename])
    Module.new do
      extend Pinky::Module
      attached = const_set(:Attached, Class.new(Pinky::Event) { field :type, String })
      renamed = const_set(:Renamed, Class.new(Pinky::Event) { field :type, String })
      attachment = const_set(:Attachment, Class.new(Pinky::Aggregate) {
        field :type, String
        invariant("the type is known", refusal: :unknown) { |a| a.type.length < 100 }
        evolve do
          creates(attached) { |e| new(type: e.type) }
          on(renamed) { |a, e| a.with(type: e.type) }
        end
      })
      const_set(:Attach, Class.new(Pinky::Operation) {
        creates attachment
        emits attached
        input { field :type, String; field :size, Integer }
        class_exec(&more)
        requires("the type is allowed", refusal: :type_not_allowed, next: "Use a photo.", &guard)
        define_method(:decide) { |input| [attached.new(type: input.type)] }
      })
      const_set(:Rename, Class.new(Pinky::Operation) {
        changes attachment
        emits renamed
        define_method(:decide) { |_attachment, _input| [renamed.new(type: "text/plain")] }
      })
      exposes(*exposes)
    end
  end

  STOPPED = /Next: no text the search tries gets past the guard "the type is allowed" of \S+Attach \(type\)\. The search tries "" and "a", and no bound changes that: write a test in test\/ that makes the call with a text the guard allows\./

  def test_a_guard_that_no_tried_text_gets_past_is_named
    found = levels(attachments).vacuous

    assert_equal %i[never_created never_accepted never_accepted], found.map(&:what)
    found.each { |never| assert_match(STOPPED, never.message) }
    found.each { |never| refute_match(/raise|or expose/, never.message) }
  end

  # `values:` changes integers alone, so with field limits only (RFC 0017) that advice stands alone where a text is what
  # stops the calls. Its twin is stopped by a number.
  def test_with_field_limits_a_guard_that_no_tried_text_gets_past_is_named_without_values
    text, number = { TextStops: {}, NumberStops: { guard: proc { |i| i.size > 5 } } }.map do |name, guard|
      mod = LevelsTest.const_set(name, attachments(**guard, exposes: %i[attach rename attach_one]))
      attach = mod.const_get(:Attach)
      mod.const_set(:AttachOne, Class.new(Pinky::Flow) {
        part attach
        ensures("the type stays") { |_b, after, i| after.attachment.type == i.type }
      })
      found = levels(mod, levels: Pinky::Internal::Search::BOUNDS.with(values: :field_limits))
      [*found.vacuous.map(&:message), found.rules.find { |rule| rule.sentence == "the type stays" }.reason]
    end

    assert_equal 5, text.size
    text.each { |message| assert_match(STOPPED, message) }
    text.each { |message| refute_match(/values:/, message) }
    number.each { |message| assert_match(/Next: set values: field_limits_and_samples/, message) }
  end

  # Each guard refuses calls too, but its answer depends on something else than the text, or a tried text gets past it.
  def test_a_guard_is_not_blamed_when_another_value_could_get_the_text_past_it
    { "another field" => proc { |i| i.size > 5 || i.type == "image/png" }, "a tried text" => proc { |i| i.type == "a" && i.size > 5 },
      "no text" => proc { |i| i.size > 5 }, "the input itself" => proc { |i| i.type == "image/png" || i == 3 } }.each do |why, guard|
      never = levels(attachments(guard:)).vacuous.find { |v| v.what == :never_accepted }

      assert never, why
      refute_match(/no text the search tries/, never.message, why)
    end
  end

  # The guard before it keeps "" out, on which it never ends. Asked by itself, it is given a limited time.
  def test_a_guard_that_never_ends_on_a_tried_text_is_not_blamed
    more = proc { requires("the type is given", refusal: :no_type, next: "Name it.") { |i| !i.type.empty? } }
    guard = proc do |i|
      sleep if i.type.empty?
      i.type == "image/png"
    end
    never = levels(attachments(guard:, more:)).vacuous.find { |v| v.what == :never_accepted }

    refute_match(/no text the search tries/, never.message)
  end

  # A flow's part refuses every text the flow is given. When an earlier part answers the text, the search didn't choose it.
  def test_a_part_that_no_tried_text_gets_past_is_named_unless_an_earlier_part_answers_the_text
    never = levels(LABELS).vacuous.select { |v| v.what == :never_accepted }.to_h { |v| [v.on, v.message] }

    assert_equal [LABELS.const_get(:Given), LABELS.const_get(:Answered)], never.keys
    assert_match(/no text the search tries gets past the guard "the label is a colour" of LevelsTest::Labels::Stick \(text\)/, never.values.first)
    refute_match(/no text the search tries/, never.values.last)
  end

  module Labels
    extend Pinky::Module
    exposes :print, :given, :answered

    class Printed < Pinky::Event
      field :text, String
    end

    class Label < Pinky::Aggregate
      field :text, String
      evolve { creates(Printed) { |e| new(text: e.text) } }
    end

    class Print < Pinky::Operation
      creates Label
      emits Printed
      answers :text
      def decide(_input) = [Printed.new(text: "grey")]
    end

    class Stick < Pinky::Operation
      creates Label
      emits Printed
      input { field :text, String }
      requires("the label is a colour", refusal: :no_colour, next: "Pick one.") { |i| i.text == "red" }
      def decide(input) = [Printed.new(text: input.text)]
    end

    class Given < Pinky::Flow
      part Stick
    end

    class Answered < Pinky::Flow
      part Print, label_id: :first_id
      part Stick
    end
  end
  LABELS = Labels

  # Without its guard, the loop runs for as long as the input says: the proof must still end.
  def test_a_guard_that_bounds_a_loop_doesnt_hang_the_proof
    mod = bank(exposes: %i[open deposit withdraw repeat])
    account = mod.const_get(:Account)
    moved = mod.const_get(:Moved)
    mod.const_set(:Repeat, Class.new(Pinky::Operation) {
      changes account
      emits moved
      input { field :times, Integer, min: 0 }
      requires("at most a trillion times", refusal: :too_many, next: "Ask for less.") { |_a, i| i.times <= 1_000_000_000_000 }
      define_method(:decide) do |_account, input|
        done = 0
        done += 1 until done == input.times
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
    mod.const_set(:Spread, Class.new(Pinky::Operation) {
      changes account
      emits moved
      input { field :size, Integer, min: 0 }
      requires("the size is at most 1000", refusal: :too_big, next: "Ask for less.") { |_a, i| i.size <= 1000 }
      define_method(:decide) do |_account, input|
        rate = input.size > 1000 ? 0 : 5
        left = 10
        left -= rate while left > 0
        [moved.new(amount: 0)]
      end
    })

    assert(levels(mod).vacuous.any? { |v| v.what == :never_refuses && v.subject.sentence == "the size is at most 1000" })
  end

  # chirp's: a search too small to accept a flow. The app has something to change, though the gap is Pinky's.
  def test_a_flows_rule_that_no_run_reached_says_what_to_raise_and_not_that_nothing_is_to_change
    { { states: 2 } => "states", { steps: 1 } => "steps" }.each do |bound, name|
      rule = level(TASKS, "the subtask is under a task", levels: Pinky::Internal::Search::BOUNDS.with(**bound))

      assert_equal [:runtime, false], [rule.level, rule.pass?]
      assert_match(/No run of the search accepted .*AddSubtask.*\nNext: check its guards .*, or raise #{name}: in pinky\.yml\./, rule.reason)
      assert_match(/This is a gap in Pinky\./, rule.reason)
      refute_match(/nothing to change/, [rule.reason, *rule.problems].join)
    end
  end

  # A counter at its field's limit, with no rule: without the guard the step fails, so the guard can refuse.
  def test_a_guard_that_keeps_a_field_within_its_limit_is_not_never_seen
    found = levels(VERSIONS)

    assert_empty found.vacuous.select { |v| v.what == :never_refuses }
  end

  module Versions
    extend Pinky::Module
    exposes :write, :bump

    class Written < Pinky::Event; end
    class Bumped < Pinky::Event; end

    class Note < Pinky::Aggregate
      field :version, Integer, max: 1000
      evolve do
        creates(Written) { |_| new(version: 0) }
        on(Bumped) { |n, _| n.with(version: n.version + 1) }
      end
    end

    class Write < Pinky::Operation
      creates Note
      emits Written
      def decide(_input) = [Written.new]
    end

    class Bump < Pinky::Operation
      changes Note
      emits Bumped
      requires("the version can still grow", refusal: :exhausted, next: "Write it again.") { |n, _| n.version < 1000 }
      def decide(_note, _input) = [Bumped.new]
    end
  end
  VERSIONS = Versions

  # tickoff's nested subtask: it takes a third task, and the search makes 2.
  def test_a_never_seen_finding_names_per_kind_when_a_full_kind_cut_the_runs
    never = levels(TASKS).vacuous.find { |v| v.what == :never_refuses }

    assert_equal TASKS.const_get(:UseParent), never.on
    assert_match(/a run should show it refuse: raise per_kind: to 3 for LevelsTest::Tasks::Task in pinky\.yml\./, never.message)
    roomier = levels(TASKS, levels: Pinky::Internal::Search::BOUNDS.with(per_kind: 3))
    assert_empty roomier.vacuous.select { |v| v.what == :never_refuses }
  end

  def test_a_never_seen_finding_names_the_steps_or_the_states_that_cut_the_runs
    short = levels(TASKS, levels: Pinky::Internal::Search::BOUNDS.with(steps: 1))
    stopped = levels(TASKS, levels: Pinky::Internal::Search::BOUNDS.with(states: 2))

    assert_match(/raise steps: in pinky\.yml/, short.vacuous.find { |v| v.what == :never_accepted }.message)
    assert_match(/raise states: in pinky\.yml/, stopped.vacuous.find { |v| v.what == :never_accepted }.message)
  end

  # A subtask is added under a task, by a flow that needs one to exist: 2 steps at least.
  module Tasks
    extend Pinky::Module
    exposes :add, :add_subtask
    exposes :use_parent, :create_under, to: :flows

    class Added < Pinky::Event; end
    class Under < Pinky::Event; end
    class Used < Pinky::Event; end

    class Task < Pinky::Aggregate
      field :depth, Integer
      evolve do
        creates(Added) { |_| new(depth: 0) }
        creates(Under) { |_| new(depth: 1) }
        on Used
      end
    end

    class Add < Pinky::Operation
      creates Task
      emits Added
      def decide(_input) = [Added.new]
    end

    class UseParent < Pinky::Operation
      changes Task
      emits Used
      requires("the parent is a task, not a subtask", refusal: :nested, next: "Pick a task.") { |t, _| t.depth.zero? }
      def decide(_task, _input) = [Used.new]
    end

    class CreateUnder < Pinky::Operation
      creates Task
      emits Under
      def decide(_input) = [Under.new]
    end

    class AddSubtask < Pinky::Flow
      part UseParent
      part CreateUnder, task_id: :subtask_id
      ensures("the subtask is under a task") { |_before, after, _input| after.task.depth.zero? }
    end
  end
  TASKS = Tasks

  # storefront: an invariant that only restates a field's limit is how the app names that limit's refusal code.
  def test_an_invariant_true_whatever_the_state_is_kept_when_a_guard_refuses_with_its_code
    found = levels(stock(refusal: :not_reserved))
    rule = found.rules.first

    assert_equal [:proved, true, nil], [rule.level, rule.pass?, rule.reason]
    assert_match(/\AThis rule restates the fields' limits\. It's kept because it justifies :not_reserved \(.*Ship, .*Release\)\.\z/,
                 rule.notes.join("\n"))
    refute(found.vacuous.any? { |v| v.what == :always_true })
  end

  def test_an_invariant_true_whatever_the_state_whose_code_no_guard_uses_is_vacuous
    found = levels(stock(refusal: :never_used))
    rule = found.rules.first

    assert_equal [:runtime, false, []], [rule.level, rule.pass?, rule.notes]
    assert(found.vacuous.any? { |v| v.what == :always_true })
  end

  # #147: a code that a guard uses says nothing about why the rule is true. Without the limits, this one still is.
  def test_a_tautology_with_a_guards_refusal_code_is_vacuous
    assert_tautology counter { |c| c.n == c.n }
  end

  def test_a_tautology_is_vacuous_though_an_unrelated_field_has_limits
    assert_tautology counter(min: 0, max: 9) { |c| c.n == c.n }
  end

  # Within the limits the solver settles it. Outside them Pinky doesn't translate bit_length, so nothing shows that the
  # limits are what make it true (here they aren't: no bit length is negative).
  def test_an_invariant_that_no_state_is_shown_to_break_without_the_limits_is_vacuous
    found = levels(stock(refusal: :not_reserved) { |i| i.reserved >= 0 || i.reserved.bit_length >= 0 })

    assert_equal [:runtime, false, []], [found.rules.first.level, found.rules.first.pass?, found.rules.first.notes]
    assert(found.vacuous.any? { |v| v.what == :always_true })
  end

  # Without min: it raises at zero and is never false, so the limit isn't what makes it true.
  def test_a_tautology_that_only_raises_without_the_limits_is_vacuous
    found = levels(stock(refusal: :not_reserved, min: 1) { |i| 100 / i.reserved == 100 / i.reserved })

    assert_equal [:runtime, false, []], [found.rules.first.level, found.rules.first.pass?, found.rules.first.notes]
    assert(found.vacuous.any? { |v| v.what == :always_true })
  end

  # A rule that the prover can't follow gets no vacuity finding. Here a step passes the unknown field to it, so it isn't
  # proved either.
  def test_a_tautology_that_the_prover_cannot_follow_in_a_step_is_not_proved
    rule = levels(counter { |c| c.n.bit_length >= 0 }).rules.first

    assert_equal [:searched, false, []], [rule.level, rule.pass?, rule.notes]
    assert_match(/bit_length/, rule.reason)
  end

  # #166: the step gives the rule a real number, and the check for a rule that checks nothing can't follow it on an
  # unknown one. Nothing shows that it can be false, so it isn't proved.
  def test_a_rule_that_nothing_shows_can_be_false_is_not_proved
    [proc { |n| n.revision.to_s.length > 0 }, proc { |n| n.revision.bit_length >= 0 }].each do |predicate|
      found = levels(notes(&predicate))
      rule = found.rules.first

      assert_equal [:searched, false], [rule.level, rule.pass?]
      assert_match(/\ANot proved: Pinky couldn't tell .*it found no state.*\nNext: .*n\.revision > 0.*accept: :searched/, rule.reason)
      assert_empty(found.vacuous.select { |v| v.what == :always_true })
    end
  end

  # A sample outside the limits would make it false, and no state has that.
  def test_a_sample_outside_a_fields_limits_shows_nothing
    found = levels(notes(revision: 200_000) { |n| n.revision.to_s == "200000" })

    assert_equal [:searched, false], [found.rules.first.level, found.rules.first.pass?]
  end

  # The step is proved, and no run of the search made it: nothing checked the rule, so accept: :searched doesn't pass.
  def test_a_rule_that_nothing_shows_can_be_false_and_no_run_reached_is_checked_at_runtime
    mod = notes { |n| n.revision > 0 }
    mod.const_get(:Write).class_eval do
      requires("the title is the code", refusal: :wrong_code, next: "Use the code.") { |input| input.title == "42" }
      ensures("the note is as asked", accept: :searched, because: "a test") { |note, _| note.revision.to_s.length > 0 }
    end
    rule = levels(mod).rules.last

    assert_equal [:runtime, false], [rule.level, rule.pass?]
    assert_match(/No run of the search accepted .*Write/, rule.reason)
  end

  def test_a_postcondition_that_nothing_shows_can_be_false_is_not_proved
    found = levels(notes(ensure_that: proc { |note, _| note.revision.to_s.length > 0 }) { |n| n.revision > 0 })

    assert_equal [[:proved, true], [:searched, false]], found.rules.map { |rule| [rule.level, rule.pass?] }
  end

  # A rule that took too long to try says so, and doesn't claim that no state breaks it: a faster machine may find one.
  def test_a_rule_whose_samples_ran_out_of_time_says_so
    reason = with_guard_seconds(0.2) do
      levels(notes { |n| sleep(0.05).then { n.revision.to_s != "-100000" } }).rules.first.reason
    end

    assert_match(/\ANot proved: .* ran past the 0\.2 seconds .* the level may differ\.\nNext: make the rule quicker/, reason)
    refute_match(/found no state/, reason)
  end

  # An app's rescue can catch the Interrupt that stops a sample, and then answer false. What a rule says after the
  # time ran out shows nothing, or a busy machine would raise a level.
  def test_a_rule_that_rescues_the_timeout_is_not_proved_by_what_it_says_then
    { Interrupt => nil, Exception => nil }.each_key do |rescued|
      slow = proc do |n|
        sleep(1) if n.revision.to_s != "1"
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
      assert_equal :proved, with_guard_seconds(0.2) { levels(notes(&quick)).rules.first.level }, rescued.name
    end
  end

  # However the rule gets to answer after its time ran out, the answer counts for nothing. Each of these holds in every
  # state that can be, and says false only once it was stopped.
  def test_a_rule_that_answers_after_the_timeout_in_any_other_way_is_not_proved
    slow = ->(n) { sleep(1) if n.revision.to_s != "1" }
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
    threaded = proc do |n|
      Thread.new { slow.call(n) }.join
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

  # The same limit says whether a guard can refuse.
  def test_a_guard_is_not_shown_to_refuse_by_what_a_rule_says_after_the_time_ran_out
    { 0.6 => true, 0 => false }.each do |seconds, never_seen|
      found = with_guard_seconds(1) { levels(rarely_refusing(seconds)) }

      assert_equal never_seen, found.vacuous.any? { |v| v.what == :never_refuses }, "#{seconds} s"
    end
  end

  # A guard that only an input no search tries gets past, and a postcondition that takes this long to say no to it.
  def rarely_refusing(seconds)
    Module.new do
      extend Pinky::Module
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

          sleep(seconds)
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

  # storefront: two rules that a shop writes, each false only for one sort of text.
  def test_a_rule_about_a_sign_or_a_second_line_is_proved
    [proc { |n| !n.title.include?("<") }, proc { |n| n.title.lines.size <= 1 }].each do |predicate|
      assert_equal :proved, levels(notes(title: "a", &predicate)).rules.first.level
    end
  end

  # Small values of every field are tried before any is drawn, so a new order of the samples draws nothing away.
  def test_small_combinations_of_several_fields_are_tried_before_any_is_drawn
    fields = %i[x y z].map { |name| Pinky::Internal::Field.declare(name, Integer, min: 0, max: 100_000) }
    tried = []
    Pinky::Internal::Proof::Samples.each(fields) { |values| tried << values.values }

    assert_includes tried.first(200), [0, 0, 2]
  end

  # The same walk can't follow these either, and a sample value makes each false.
  def test_a_rule_that_a_sample_value_makes_false_is_proved
    rule = levels(notes { |n| n.revision.to_s != "0" }).rules.first
    text = levels(notes(ensure_that: proc { |note, input| note.title == input.title }) { |n| n.revision > 0 })

    assert_equal [:proved, true], [rule.level, rule.pass?]
    assert_equal [:proved, :proved], text.rules.map(&:level)
  end

  # An app may cap a text higher than any sample: the solver builds one that is longer.
  def test_a_rule_that_only_a_very_long_text_makes_false_is_proved
    mod = notes { |n| n.revision > 0 }
    mod.const_get(:Write).class_eval do
      requires("the title fits", refusal: :too_long, next: "Shorten it.") { |input| input.title.length <= 500_000 }
      ensures("the note's title fits") { |note, _| note.title.length <= 500_000 }
    end

    assert_equal [:proved, :proved], levels(mod).rules.map(&:level)
  end

  # No sample is near this number: the solver finds it.
  def test_a_rule_that_only_the_solver_shows_false_is_proved
    rule = levels(notes { |n| n.revision != 123_456 }).rules.first

    assert_equal [:proved, true], [rule.level, rule.pass?]
  end

  # A note that is only created, with a revision of 1. The block is its invariant.
  def notes(ensure_that: nil, revision: 1, title: nil, &predicate)
    Module.new do
      extend Pinky::Module
      exposes :write
      written = const_set(:Written, Class.new(Pinky::Event) { field :title, String })
      note = const_set(:Note, Class.new(Pinky::Aggregate) {
        field :title, String
        field :revision, Integer, **(revision > 1 ? { min: revision, max: revision } : {})
        invariant("the note is numbered", &predicate)
        evolve { creates(written) { |event| new(title: title || event.title, revision:) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) {
        creates note
        emits written
        input { field :title, String }
        ensures("the note is as asked", &ensure_that) if ensure_that
        define_method(:decide) { |input| [written.new(title: input.title)] }
      })
    end
  end

  def assert_tautology(mod)
    found = levels(mod)
    rule = found.rules.first

    assert_equal [:runtime, false, []], [rule.level, rule.pass?, rule.notes]
    finding = found.vacuous.find { |v| v.what == :always_true && v.subject.sentence == "at most one" }
    assert_match(/Next: remove it/, finding.message)
  end

  # Here the prover can't tell whether min: 0 is what makes the rule true, so it may be the rule that names the limit.
  def test_a_named_limit_that_the_prover_cannot_settle_is_never_told_to_be_removed
    found = levels(stock(refusal: :not_reserved) { |i| i.reserved >= 0 || i.reserved.bit_length >= 0 })
    message = found.vacuous.find { |v| v.what == :always_true }.message

    assert_match(/\Amay protect nothing: /, message)
    assert_match(/couldn't tell whether the limits are what make it true\.\nNext: write the limit plainly.*or keep the rule/, message)
    refute_match(/remove/, message)
    assert_includes found.rules.first.problems.join, "write the limit plainly"
  end

  # A counter with a guard and a postcondition that use the code :full, so that the guard is justified. The block is its
  # invariant, with the same code. The limits are those of a second field that no rule reads.
  def counter(min: nil, max: nil, &predicate)
    Module.new do
      extend Pinky::Module
      exposes :open, :increment
      opened = const_set(:Opened, Class.new(Pinky::Event))
      added = const_set(:Added, Class.new(Pinky::Event))
      item = const_set(:Counter, Class.new(Pinky::Aggregate) {
        field :n, Integer
        field :other, Integer, min: min, max: max
        invariant("at most one", refusal: :full, &predicate)
        evolve do
          creates(opened) { |_| new(n: 0, other: 0) }
          on(added) { |c, _| c.with(n: c.n + 1) }
        end
      })
      const_set(:Open, Class.new(Pinky::Operation) {
        creates item
        emits opened
        define_method(:decide) { |_input| [opened.new] }
      })
      const_set(:Increment, Class.new(Pinky::Operation) {
        changes item
        emits added
        requires("there is room", refusal: :full, next: "Open another.") { |c, _| c.n < 1 }
        ensures("the result is at most one", refusal: :full) { |_, after, _| after.n <= 1 }
        define_method(:decide) { |_counter, _input| [added.new] }
      })
    end
  end

  def stock(refusal:, min: 0, &predicate)
    predicate ||= proc { |i| i.reserved >= 0 }
    Module.new do
      extend Pinky::Module
      exposes :open, :ship, :release
      opened = const_set(:Opened, Class.new(Pinky::Event))
      taken = const_set(:Taken, Class.new(Pinky::Event))
      item = const_set(:Item, Class.new(Pinky::Aggregate) {
        field :reserved, Integer, min: min
        invariant("no unit leaves the reserved ones that wasn't reserved", refusal:, &predicate)
        evolve do
          creates(opened) { |_| new(reserved: min + 1) }
          on(taken) { |i, _| i.with(reserved: i.reserved - 1) }
        end
      })
      const_set(:Open, Class.new(Pinky::Operation) {
        creates item
        emits opened
        define_method(:decide) { |_input| [opened.new] }
      })
      %i[Ship Release].each do |name|
        const_set(name, Class.new(Pinky::Operation) {
          changes item
          emits taken
          requires("a unit is reserved", refusal: :not_reserved, next: "Reserve one.") { |i, _| i.reserved > min }
          define_method(:decide) { |_item, _input| [taken.new] }
        })
      end
    end
  end

  # storefront's: a proof bounded short, so that it is fast, and levels judged on the search that the app really runs.
  def test_the_levels_can_be_judged_on_a_longer_search_than_the_proofs
    short = Pinky::Internal::Search::BOUNDS.with(steps: 1)
    longer = Pinky::Internal::Search::BOUNDS.with(steps: 3)
    alone = level(TASKS, "the subtask is under a task", bounds: short)

    assert_equal [:runtime, 1], [alone.level, alone.search.steps]
    assert_match(/No run of the search accepted .*AddSubtask/, alone.reason)
    [longer, Pinky::Internal::Search.run(TASKS, bounds: longer)].each do |search|
      rule = level(TASKS, "the subtask is under a task", bounds: short, levels: search)

      assert_equal [:searched, "searched up to 3 steps, with 2 of each kind and a few sample values per field"], [rule.level, rule.words]
    end
  end

  def test_a_rule_that_only_the_levels_search_breaks_fails
    mod = Boxes.with { ensures("the box is small") { |_b, after, _i| after.box.items < 2 } }
    none = Pinky::Internal::Search::BOUNDS.with(steps: 0)
    rule = levels(mod, bounds: none, levels: Pinky::Internal::Search::BOUNDS).rules.first

    assert_equal [:runtime, false], [rule.level, rule.pass?]
    assert_match(/broke the rule "the box is small"/, rule.problems.join)
  end
end
