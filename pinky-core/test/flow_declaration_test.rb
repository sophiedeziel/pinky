# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

# What a flow may be made of, and what its rules may see (RFC 0004, "Boundaries"; RFC 0008, "The DSL").
class FlowDeclarationTest < Minitest::Test
  include Misdeclared

  module Passes
    extend Pinky::BoundedContext
    exposes :issue, :top_up, :show_pass
    exposes :use_rides, to: :flows

    class PassIssued < Pinky::Event
      field :rides, Integer
    end

    class RidesUsed < Pinky::Event
      field :rides, Integer
    end

    class Pass < Pinky::Aggregate
      field :rides_left, Integer

      evolve do
        creates(PassIssued) { |event| new(rides_left: event.rides) }
        on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
      end
    end

    class Issue < Pinky::Operation
      creates Pass
      emits PassIssued
      input { field :rides, Integer, min: 1 }

      def decide(input) = [PassIssued.new(rides: input.rides)]
    end

    class TopUp < Pinky::Operation
      changes Pass
      emits RidesUsed

      def decide(_pass, _input) = [RidesUsed.new(rides: -1)]
    end

    class ShowPass < Pinky::Operation
      reads Pass
      answers :rides_left
    end

    class UseRides < Pinky::Operation
      changes Pass
      emits RidesUsed
      input { field :rides, Integer, min: 1 }

      requires("the pass has enough rides", refusal: :not_enough_rides) { |pass, input| input.rides <= pass.rides_left }

      def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
    end
  end

  # Exposes rides to flows, and exposes a read of the pass, so a flow's rules see what that read answers.
  module Cards
    extend Pinky::BoundedContext
    exposes :issue_card, :show_card
    exposes :use_card_rides, to: :flows

    class CardIssued < Pinky::Event
      field :rides, Integer
    end

    class CardRidesUsed < Pinky::Event
      field :rides, Integer
    end

    class Card < Pinky::Aggregate
      field :rides_left, Integer
      field :secret, String

      evolve do
        creates(CardIssued) { |event| new(rides_left: event.rides, secret: "x") }
        on(CardRidesUsed) { |card, event| card.with(rides_left: card.rides_left - event.rides) }
      end
    end

    class IssueCard < Pinky::Operation
      creates Card
      emits CardIssued
      input { field :rides, Integer, min: 1 }

      def decide(input) = [CardIssued.new(rides: input.rides)]
    end

    class UseCardRides < Pinky::Operation
      changes Card
      emits CardRidesUsed
      input { field :rides, Integer, min: 1 }

      def decide(_card, input) = [CardRidesUsed.new(rides: input.rides)]
    end

    class ShowCard < Pinky::Operation
      reads Card
      answers :rides_left
    end
  end

  # Exposes a part to flows, and exposes no read: a flow's rules see nothing of its vouchers.
  module Vouchers
    extend Pinky::BoundedContext
    exposes :hand_out
    exposes :redeem, to: :flows

    class VoucherHandedOut < Pinky::Event
    end

    class VoucherRedeemed < Pinky::Event
    end

    class Voucher < Pinky::Aggregate
      field :used, Integer

      evolve do
        creates(VoucherHandedOut) { |_event| new(used: 0) }
        on(VoucherRedeemed) { |voucher, _event| voucher.with(used: voucher.used + 1) }
      end
    end

    class HandOut < Pinky::Operation
      creates Voucher
      emits VoucherHandedOut

      def decide(_input) = [VoucherHandedOut.new]
    end

    class Redeem < Pinky::Operation
      changes Voucher
      emits VoucherRedeemed

      def decide(_voucher, _input) = [VoucherRedeemed.new]
    end
  end

  # Its gift holds a voucher of its own: a reader named like the Vouchers aggregate it can't see.
  module Gifts
    extend Pinky::BoundedContext
    exposes :wrap

    class GiftWrapped < Pinky::Event
      field :voucher, Integer
    end

    class Gift < Pinky::Aggregate
      field :voucher, Integer

      evolve do
        creates(GiftWrapped) { |event| new(voucher: event.voucher) }
      end
    end

    class Wrap < Pinky::Operation
      creates Gift
      emits GiftWrapped
      input { field :value, Integer, min: 1 }

      def decide(input) = [GiftWrapped.new(voucher: input.value)]
    end
  end

  module Trips
    extend Pinky::BoundedContext
    exposes :two_passes, :with_card

    # Two passes: each part's pass_id is renamed, so the flow asks for both.
    class TwoPasses < Pinky::Flow
      part Passes::UseRides, pass_id: :my_pass_id, rides: :my_rides
      part Passes::UseRides, pass_id: :your_pass_id, rides: :your_rides

      ensures("both passes paid") do |before, after, input|
        before.my_pass.rides_left - after.my_pass.rides_left == input.my_rides &&
          before.your_pass.rides_left - after.your_pass.rides_left == input.your_rides
      end
    end

    class WithCard < Pinky::Flow
      part Cards::UseCardRides

      ensures("the card paid") { |before, after, input| before.card.rides_left - after.card.rides_left == input.rides }
    end
  end

  def flow(home = Trips, &) = Class.new(Pinky::Flow, &).tap { |made| home.const_set(:"Made#{made.object_id}", made) }

  def test_renamed_parts_take_values_of_their_own
    assert_equal %i[my_pass_id my_rides your_pass_id your_rides], Trips::TwoPasses.plan.input.fields.map(&:name)

    Pinky.from_empty do
      mine, yours = [3, 5].map { |rides| Passes.issue(rides:).value.fetch(:pass_id) }

      answer = Trips.two_passes(my_pass_id: mine, my_rides: 1, your_pass_id: yours, your_rides: 2)

      assert_equal({ my_pass_id: mine, your_pass_id: yours }, answer.value)
      assert_equal :not_enough_rides, Trips.two_passes(my_pass_id: mine, my_rides: 1, your_pass_id: yours, your_rides: 4).refusal.code
    end
  end

  def test_another_modules_aggregate_is_seen_through_its_exposed_read
    Pinky.from_empty do
      card = Cards.issue_card(rides: 4).value.fetch(:card_id)

      assert_predicate Trips.with_card(card_id: card, rides: 3), :ok?
    end
  end

  def test_a_rule_can_not_see_what_the_exposed_read_does_not_answer
    made = flow do
      part Cards::UseCardRides
      ensures("the secret stays") { |before, after, _input| before.card.secret == after.card.secret }
    end

    Pinky.from_empty do
      card = Cards.issue_card(rides: 4).value.fetch(:card_id)
      error = assert_raises(Pinky::Violation) { Pinky::Internal.run_flow(made, { card_id: card, rides: 1 }) }
      assert_match(/asked for secret of .*Card, of another module, and no read that it exposes to everyone answers that\.\nNext: add secret to the answers of .*ShowCard\. .* a listing isn't one\.\z/, error.message)
    end
  end

  # An app with an item that `answers` shows, and a flow of another module whose rule is `rule`.
  def shop(answers, rule)
    home = Module.new.tap { |mod| self.class.const_set("Shop#{mod.object_id}", mod) }
    home.module_eval(<<~RUBY)
      extend Pinky::BoundedContext
      exposes :make, :show_item
      exposes :sell, :find_item, to: :flows
      class Made < Pinky::Event; field :stock, Integer; field :order, Integer; end
      class Sold < Pinky::Event; end
      class Item < Pinky::Aggregate
        field :stock, Integer
        field :order, Integer
        def left = stock - 1
        def spent? = stock == 0
        def under(most) = stock < most
        evolve { creates(Made) { |event| new(stock: event.stock, order: event.order) }; on(Sold) { |item, _| item.with(stock: item.stock - 1) } }
      end
      class Make < Pinky::Operation; creates Item; emits Made; def decide(_) = [Made.new(stock: 3, order: 7)]; end
      class Sell < Pinky::Operation; changes Item; emits Sold; def decide(*) = [Sold.new]; end
      class ShowItem < Pinky::Operation; reads Item; answers #{answers}; end
      class FindItem < Pinky::Operation; reads Item; answers :order; end
    RUBY
    made = flow { part home.const_get(:Sell); class_eval("ensures('asks') { |_before, after, _input| #{rule} }") }
    Pinky.from_empty do
      id = home.make.value.fetch(:item_id)
      assert_predicate Pinky::Internal.run_flow(made, { item_id: id }), :ok?
      home.show_item(item_id: id).value
    end
  end

  # Each Next: is followed, and both the flow and the read then answer (storefront, on #295).
  def test_what_to_add_to_the_answers_of_another_module_s_read
    asked = ->(rule) { assert_raises(Pinky::Violation) { shop(":stock", rule) }.message }

    # FindItem answers it too, to flows only.
    assert_match(/no read that it exposes to everyone answers that\.\nNext: add order to the answers of \S+::ShowItem\. A flow's/, asked.call("after.item.order == 7"))
    assert_equal({ stock: 2, order: 7 }, shop(":stock, :order", "after.item.order == 7"))

    left = asked.call("after.item.left == 1")
    assert_match(/Next: add the values that left comes from to the answers of \S+::ShowItem, and work it out from them in the rule\. If it gives .*, such as left: Integer\. A flow's/, left)
    assert_equal({ stock: 2 }, shop(":stock", "after.item.stock - 1 == 1"))
    assert_equal({ stock: 2, left: 1 }, shop(":stock, #{left[/such as (left: Integer)/, 1]}", "after.item.left == 1"))

    # No read can answer true or false, nor a method that asks for a value.
    ["!after.item.spent?", "after.item.under(3)"].each { |rule| assert_match(/ in the rule\. A flow's/, asked.call(rule)) }
    assert_equal({ stock: 2 }, shop(":stock", "after.item.stock != 0 && after.item.stock < 3"))
  end

  # What the aggregate doesn't have either: a typo, or what Ruby itself asks of a value, as flatten does.
  def test_what_the_aggregate_does_not_have_stays_ruby_s_error
    run = lambda do |rule|
      made = flow { part Cards::UseCardRides; ensures("asks", &rule) }
      Pinky.from_empty { Pinky::Internal.run_flow(made, { card_id: Cards.issue_card(rides: 4).value.fetch(:card_id), rides: 1 }) }
    end

    assert_raises(NoMethodError) { run.call(proc { |_before, after, _input| after.card.rides_lfet }) }
    assert_predicate run.call(proc { |_before, after, _input| [after.card].flatten.size == 1 && after.card.rides_left == 3 }), :ok?
  end

  def test_a_rule_that_names_an_aggregate_with_no_exposed_read_is_refused
    made = flow do
      part Vouchers::Redeem
      ensures("the voucher is used once") { |before, after, _input| after.voucher.used == before.voucher.used + 1 }
    end

    error = assert_misdeclared { made.plan }
    assert_match(/about voucher, of another module that exposes no read of it\.\nNext: expose a read/, error.message)

    silent = flow do
      part Vouchers::Redeem
      ensures("nothing to see") { |_before, _after, _input| true }
    end
    Pinky.from_empty do
      voucher = Vouchers.hand_out.value.fetch(:voucher_id)
      assert_predicate Pinky::Internal.run_flow(silent, { voucher_id: voucher }), :ok?, "a rule that doesn't name it is fine"
    end
  end

  def test_a_reader_of_the_flows_own_aggregate_may_share_a_hidden_aggregates_name
    made = flow(Gifts) do
      part Gifts::Wrap
      part Vouchers::Redeem
      ensures("the gift holds its value") { |_before, after, input| after.gift.voucher == input.value }
    end

    Pinky.from_empty do
      voucher = Vouchers.hand_out.value.fetch(:voucher_id)
      assert_predicate Pinky::Internal.run_flow(made, { value: 5, voucher_id: voucher }), :ok?
    end
  end

  def test_a_hidden_aggregate_is_refused_on_before_and_after_however_they_are_named
    rules = [
      proc { |before, _after, _input| before.voucher.used.zero? },
      proc { |_before, after, _input| after.voucher.used == 1 },
      proc { _2.voucher.used == 1 }
    ]
    rules.each do |rule|
      made = flow do
        part Vouchers::Redeem
        ensures("the voucher is used", &rule)
      end

      error = assert_misdeclared { made.plan }
      assert_match(/about voucher, of another module that exposes no read of it\.\nNext: expose a read/, error.message)
    end
  end

  # From Ruby 3.4, `it` is the block's first value, before. Until then it is a method call like any other (RFC 0004,
  # "Between modules"), so the rule names no aggregate when declared, and raises when it runs.
  def test_a_hidden_aggregate_named_through_it
    made = flow do
      part Vouchers::Redeem
      ensures("the voucher is unused") { it.voucher.used.zero? }
    end

    if RUBY_VERSION >= "3.4"
      error = assert_misdeclared { made.plan }
      assert_match(/about voucher, of another module that exposes no read of it\.\nNext: expose a read/, error.message)
    else
      made.plan
      Pinky.from_empty do
        voucher = Vouchers.hand_out.value.fetch(:voucher_id)
        error = assert_raises(NameError) { Pinky::Internal.run_flow(made, { voucher_id: voucher }) }
        assert_equal :it, error.name
      end
    end
  end

  # Before and after are only given to it, on what is no aggregate (#338).
  def test_a_helper_may_have_the_name_of_a_hidden_aggregate
    helper = Module.new { def self.voucher(*, **) = 7 }
    self.class.const_set(:Help, helper)
    {
      silent: [proc { |_before, after, _input| Help.voucher(after) == 7 }, proc { |before, after, _input| Help.voucher(1, before.gift, x: after) == 7 },
               proc { |_before, after, input| input.value == 5 && Help.voucher(after) == 7 }, proc { Help.voucher(_2) == 7 }],
      refused: [proc { |_before, after, _input| after.voucher(Help, after) }, proc { |_before, after, _input| after.voucher(Help, x: after) },
                proc { |before, after, _input| (before ? after : Help).voucher(after) }, proc { |before, after, _input| after.voucher(before ? Help : 1, after) },
                proc { |_before, after, _input| after&.voucher(Help, after) }, proc { |_before, after, _input| [after, Help].first.voucher(after) },
                proc { |_before, after, _input| after.voucher(Help, &after) }, proc { |_before, after, _input| Help.voucher(after) && after.voucher(after) }]
    }.each do |expected, rules|
      rules.each_with_index do |rule, at|
        made = flow(Gifts) do
          part Gifts::Wrap
          part Vouchers::Redeem
          ensures("it says so", &rule)
        end
        next assert_match(/ If voucher is a method of something else there, such as a helper, give it another name\.\z/, assert_misdeclared { made.plan }.message, at) if expected == :refused

        voucher = Vouchers.hand_out.value.fetch(:voucher_id)
        assert_predicate Pinky::Internal.run_flow(made, { value: 5, voucher_id: voucher }), :ok?, at
      end
    end
  ensure
    self.class.send(:remove_const, :Help)
  end

  # A call on after that is given something is seen only when before or after is read last, right before it. Any other one
  # is accepted when declared, as after.voucher(1) is, and raises when the flow runs (storefront, on #372).
  def test_a_hidden_aggregate_asked_for_with_the_answer_of_a_helper_raises_when_the_flow_runs
    self.class.const_set(:Help, Module.new { def self.voucher(*) = 7 })
    [proc { |_before, after, _input| after.voucher(1) }, proc { |_before, after, _input| after.voucher(Help.voucher(after)) },
     proc { |_before, after, _input| after.voucher(Help.voucher(after), Help) }].each_with_index do |rule, at|
      made = flow(Gifts) do
        part Gifts::Wrap
        part Vouchers::Redeem
        ensures("it says so", &rule)
      end
      made.plan
      voucher = Vouchers.hand_out.value.fetch(:voucher_id)
      error = assert_raises(Pinky::Violation, "rule #{at}") { Pinky::Internal.run_flow(made, { value: 5, voucher_id: voucher }) }
      assert_match(/asked for voucher, of another module that exposes no read of it\.\nNext: expose a read/, error.message, at)
    end
  ensure
    self.class.send(:remove_const, :Help)
  end

  def test_a_hidden_aggregate_read_through_another_value_raises_when_the_rule_asks_for_it
    made = flow do
      part Vouchers::Redeem
      ensures("the voucher is used") do |_before, after, _input|
        seen = after
        seen.voucher.used == 1
      end
    end

    made.plan
    Pinky.from_empty do
      voucher = Vouchers.hand_out.value.fetch(:voucher_id)
      error = assert_raises(Pinky::Violation) { Pinky::Internal.run_flow(made, { voucher_id: voucher }) }
      assert_match(/asked for voucher, of another module that exposes no read of it\.\nNext: expose a read/, error.message)
    end
  end

  def test_a_part_only_exposed_by_another_module_is_refused
    made = flow { part Passes::TopUp }

    error = assert_misdeclared { made.plan }
    assert_match(/has a part .*TopUp, which .*Passes exposes to everyone, not to flows\.\nNext: move :top_up to exposes …, to: :flows in /, error.message)
  end

  def test_an_operation_of_the_flows_own_module_need_not_be_exposed_to_flows
    made = Class.new(Pinky::Flow) { part Passes::Issue }
    Passes.const_set(:OwnFlow, made)

    assert_equal [:rides], made.plan.input.fields.map(&:name)
  end

  def test_pinky_is_refused_as_a_renamed_name
    error = assert_misdeclared { flow { part Passes::UseRides, rides: :pinky } }
    assert_match(/no input may be called pinky/, error.message)
  end

  def test_a_rename_is_a_name_of_its_own
    assert_misdeclared { flow { part Passes::UseRides, rides: "rides" } }
    assert_misdeclared { flow { part Passes::UseRides, rides: :hash } }
    assert_misdeclared { flow { part Passes::UseRides, rides: :n, pass_id: :n } }
  end

  # A rename of a name that the part doesn't have would do nothing, without a word (#278).
  def test_a_rename_names_what_the_part_takes_or_answers
    error = assert_misdeclared { flow { part Passes::UseRides, ridez: :n }.plan }
    assert_match(/renames :ridez, which .*UseRides neither takes nor answers\.\nNext: write rides: :n if that is what you meant, or rename one of its own names: pass_id, rides\.\z/, error.message)
    error = assert_misdeclared { flow { part Passes::ShowPass, zzz: :n }.plan }
    assert_match(/\nNext: rename one of its own names: pass_id, rides_left\.\z/, error.message)

    # What it prints is written as it is, with a line below, which `rides:` alone would take for its value.
    pair = assert_misdeclared { flow { part Passes::UseRides, ridez: :n }.plan }.message[/write (.+) if that/, 1]
    fixed = flow { class_eval("part FlowDeclarationTest::Passes::UseRides, #{pair}\nensures('paid') { |before, after, input| before.pass.rides_left - after.pass.rides_left == input.n }") }
    assert_equal %i[pass_id n], fixed.plan.input.fields.map(&:name)
    # A name that is renamed already isn't offered again.
    error = assert_misdeclared { flow { part Passes::UseRides, rides: :n, ridez: :m }.plan }
    refute_match(/that is what you meant/, error.message)

    # An input and the id that a change takes, the id that a creation answers, and what a read takes and answers.
    [[Passes::UseRides, { rides: :n, pass_id: :mine }], [Passes::Issue, { rides: :n, pass_id: :mine }],
     [Passes::ShowPass, { pass_id: :mine, rides_left: :left }]].each do |operation, renames|
      home = operation == Passes::UseRides ? Trips : Passes
      assert flow(home) { part operation, **renames }.plan
    end
  end

  def test_two_parts_that_answer_the_same_id_are_refused
    made = flow(Cards) do
      part Cards::IssueCard
      part Cards::IssueCard, rides: :more
    end

    error = assert_misdeclared { made.plan }
    assert_match(/two parts that answer card_id\.\nNext: rename one with card_id: :another_name/, error.message)

    renamed = flow(Cards) do
      part Cards::IssueCard
      part Cards::IssueCard, card_id: :spare
    end
    Pinky.from_empty do
      answer = Pinky::Internal.run_flow(renamed, { rides: 2 })
      refute_equal answer.value.fetch(:card_id), answer.value.fetch(:spare)
    end
  end

  def test_a_part_is_an_operation
    assert_misdeclared { flow { part Passes } }
    assert_misdeclared { flow { part Class.new(Pinky::Flow) } }
    assert_misdeclared { flow {}.plan }
  end

  def test_two_kinds_of_one_name_are_refused
    made = flow do
      part Passes::UseRides, rides: :n
      part Cards::UseCardRides, card_id: :n
    end
    assert_misdeclared { made.plan }
  end

  def test_a_flow_is_never_exposed_to_flows
    made = Class.new(Pinky::Flow) { part Passes::Issue }
    assert_misdeclared do
      Module.new do
        extend Pinky::BoundedContext
        const_set(:Both, made)
        exposes :both, to: :flows
      end
    end
  end

  def test_a_flow_can_not_inherit
    assert_misdeclared { Class.new(Trips::TwoPasses) }
  end

  def test_a_rule_is_given_three_values
    made = flow do
      part Cards::UseCardRides
      ensures("too many") { |_before, _after, _input, _more| true }
    end
    assert_misdeclared { made.plan }
    assert_misdeclared { flow { ensures("twice") { true }; ensures("twice") { true } } }
  end
end
