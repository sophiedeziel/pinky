# frozen_string_literal: true

require "minitest/autorun"
require "json"
require_relative "support/exported"

# What pnk spec checks beside the rules (RFC 0016, "A call and a step", "Checking a spec", "Flows"; #180): each call part by part with
# its _ensures, the conditions that never refused, the limits that were never tried, the ASSUMEs of the specs that this one uses, and
# whether an action that never ran needs more steps. TLC alone passes each of the mistakes here. Each case has its twin.
class DesignCallsTest < Minitest::Test
  include Exported

  # An account has a balance and points. A bonus credits points, and then a check refuses more than 2: so no stored state has more.
  BANK = <<~'TLA'
    ---- MODULE Bank ----
    EXTENDS Integers, TLC, Pinky
    CONSTANTS AccountIds, AccountIds_elsewhere, Deposit_amount, Bonus_points
    ASSUME AccountIds \cap AccountIds_elsewhere = {}
    ASSUME Deposit_amount \subseteq Int
    ASSUME Bonus_points \subseteq Int
    VARIABLES account

    AccountIds_given == DOMAIN account \cup AccountIds_elsewhere

    Init == account = <<>>

    Open(account_id) == account' = account @@ (account_id :> [balance |-> 0, points |-> 0])

    Deposit(account_id, amount) ==
      /\ invalid_input:: amount \in 1..500
      /\ not_found:: account_id \in DOMAIN account
      /\ account' = DEPOSITED

    Deposit_ensures(before, after, account_id, amount) == after[account_id].balance = before[account_id].balance + amount

    Credit_allowed(before, account_id, points) ==
      /\ not_found:: account_id \in DOMAIN before
    CREDIT
    Credit_after(before, account_id, points) == [before EXCEPT ![account_id].points = @ + points]

    Check_allowed(before, account_id) == too_many:: before[account_id].points <= 2

    Bonus(account_id, points) ==
      LET account_1 == Credit_after(account, account_id, points)
      IN /\ invalid_input:: points \in 1..3
         /\ Credit_allowed(account, account_id, points)
         /\ Check_allowed(account_1, account_id)
         /\ account' = account_1

    Operations ==
      \/ \E account_id \in AccountIds \ DOMAIN account : Open(account_id)
      \/ \E account_id \in AccountIds_given, amount \in Deposit_amount : Deposit(account_id, amount)
      \/ \E account_id \in AccountIds_given, points \in Bonus_points : Bonus(account_id, points)

    Environment == FALSE

    Next == Operations \/ Environment

    Within_steps == TLCGet("level") <= 3

    \* An account never has more than 2 points.
    Account_1 == \A account_id \in DOMAIN account : account[account_id].points <= 2
    ====
  TLA
  DEPOSITED = "[account EXCEPT ![account_id].balance = @ + amount]"
  CREDIT = "  /\\ over:: before[account_id].points + points <= 2\n"
  BANK_CFG = <<~CFG
    INIT Init
    NEXT Next
    CONSTRAINT Within_steps
    CHECK_DEADLOCK FALSE
    INVARIANTS
      Account_1
    CONSTANTS
      AccountIds = {a1}
      AccountIds_elsewhere = {a0}
      Deposit_amount = {0, 1, 501}
      Bonus_points = {0, 1, 3, 4}
  CFG

  def bank(deposited: DEPOSITED, credit: CREDIT, config: BANK_CFG)
    write("spec/Bank.cfg", config)
    write("spec/Bank.tla", BANK.sub("DEPOSITED", deposited).sub("CREDIT\n", credit))
  end

  def check(spec, modules = []) = TLA::Design.new(real_java, modules, revision: "1111111111111111111111111111111111111111").check(spec)

  def saved(result) = JSON.parse(result.saved)

  # Without the guard on credits, the first part of Bonus(3) leaves 3 points, and the check refuses the call. No state with 3 points is ever
  # stored, so TLC finds no rule broken. Checked after the part, Account_1 is.
  def test_a_part_that_breaks_a_rule_before_a_later_refusal_is_found
    result = check(bank(credit: ""))

    assert_equal 1, result.exit_code
    assert_match(/: a call of Bonus breaks Account_1 after its part Credit, within 3 steps\. The shortest run to the state where that call is made:\n  1\. Init\n/,
                 result.lines.join("\n"))
    assert_match(/\n  2\. Open\n/, result.lines.join("\n"))
    assert_equal "change Bonus so that it refuses that call, or change Account_1. Then run pnk spec again.", result.next_step
    assert_equal [1, ["Account_1"]], saved(result).values_at("exit_code", "broken")

    assert_equal 0, check(bank).exit_code
  end

  # A deposit that stores nothing is a step that changes nothing, which TLC never tells from no step. Deposit_ensures is broken by the call.
  def test_a_deposit_that_changes_nothing_is_found
    result = check(bank(deposited: "account"))

    assert_equal 1, result.exit_code
    assert_match(/: a call of Deposit breaks Deposit_ensures, within 3 steps\./, result.lines.first)
    assert_equal ["Deposit_ensures"], saved(result)["broken"]
  end

  # printfarm's case on #472: a label around a part hid it, and pnk spec passed. A label changes nothing of what the part is, so the part is
  # checked all the same, and the conditions inside it are still named. Its twin is the guard on credits.
  def test_a_part_with_a_label_is_checked_all_the_same
    labelled = ->(spec) { spec.tap { |file| File.write(file, File.read(file).sub("/\\ Credit_allowed(account", "/\\ credit_ok:: Credit_allowed(account")) } }
    result = check(labelled.call(bank(credit: "")))

    assert_equal 1, result.exit_code
    assert_match(/: a call of Bonus breaks Account_1 after its part Credit, within 3 steps\./, result.lines.first)

    twin = check(labelled.call(bank(config: BANK_CFG.sub("Deposit_amount = {0, 1, 501}", "Deposit_amount = {1, 2}").sub("Bonus_points = {0, 1, 3, 4}", "Bonus_points = {1, 2}"))))
    assert_equal 0, twin.exit_code
    assert_includes saved(twin)["never_refused"], "Bank.tla:24: over, in Credit_allowed"
    refute(saved(twin)["never_refused"].any? { |one| one.include?("credit_ok") })
  end

  # printfarm's round 2 on #472: a part that Checks doesn't read as one passed in silence. Each such form is no answer now, with its line, and
  # the twin of each is the plain part, which is checked.
  def test_a_part_in_a_form_that_isnt_checked_is_no_answer
    plain = "/\\ Credit_allowed(account, account_id, points)"
    { "/\\ Credit_ok(account, account_id, points)" => /Credit_allowed is inside the definition Credit_ok, where pnk spec doesn't check it as a part of a flow/,
      "/\\ LET p2 == points IN Credit_allowed(account, account_id, p2)" => /Credit_allowed is inside a LET, where pnk spec doesn't check it/,
      "/\\ IF points > 0 THEN Credit_allowed(account, account_id, points) ELSE FALSE" => /Credit_allowed is inside IF, where pnk spec doesn't check it/,
      "/\\ NotCompared(\"why\", Credit_allowed(account, account_id, points))" => /Credit_allowed is inside NotCompared, where pnk spec doesn't check it/ }.each do |line, words|
      spec = bank(credit: "").tap do |file|
        File.write(file, File.read(file).sub(plain, line).sub("Check_allowed(before", "Credit_ok(before, account_id, points) == Credit_allowed(before, account_id, points)\nCheck_allowed(before"))
      end
      message = assert_no_answer(words) { check(spec) }
      assert_match(%r{spec/Bank\.tla:\d+: }, message)
      assert_match(/\nNext: write it as \/\\ Credit_allowed\(before, …\) in the action itself, with a LET such as state_1 == Credit_after\(before, …\), as pnk export tla does\.\z/, message)
    end
    assert_equal 1, check(bank(credit: "")).exit_code
  end

  # The forms that pnk export tla writes: \E for a value that the code makes, before the LET or as the last part of the list. The parts
  # inside are checked as they are without it. The twin of each keeps the guard on credits.
  def test_a_part_after_an_exists_is_checked
    bonus = /^Bonus\(account_id, points\) ==\n.*?(?=\n\nOperations)/m
    { "before the LET" => "Bonus(account_id, points) ==\n  \\E extra \\in {0} :\n    LET account_1 == Credit_after(account, account_id, points + extra)\n    IN /\\ points \\in 1..3\n" \
                          "       /\\ Credit_allowed(account, account_id, points + extra)\n       /\\ Check_allowed(account_1, account_id)\n       /\\ account' = account_1",
      "as the last part" => "Bonus(account_id, points) ==\n  /\\ invalid_input:: points \\in 1..3\n  /\\ \\E extra \\in {0} :\n       LET account_1 == Credit_after(account, account_id, points + extra)\n" \
                            "       IN /\\ Credit_allowed(account, account_id, points + extra)\n          /\\ Check_allowed(account_1, account_id)\n          /\\ account' = account_1" }.each do |where, text|
      written = ->(spec) { spec.tap { |file| File.write(file, File.read(file).sub(bonus, text)) } }
      result = check(written.call(bank(credit: "")))
      assert_equal 1, result.exit_code, where
      assert_match(/: a call of Bonus breaks Account_1 after its part Credit, within 3 steps\./, result.lines.first, where)
      assert_equal 0, check(written.call(bank)).exit_code, where
    end
  end

  # The form of tickoff's exports: X_after takes a value that the code makes, any_points, which X_allowed doesn't, and X_keeps says what
  # it can be. The state after the part is the one that the action writes, and only where X_keeps holds. Its twin keeps the guard.
  def test_a_part_whose_after_takes_more_than_its_allowed_is_checked
    bonus = /^Bonus\(account_id, points\) ==\n.*?(?=\n\nOperations)/m
    text = <<~'PART'.chomp
      Credit_more(before, account_id, points, any_points) == [before EXCEPT ![account_id].points = @ + any_points]
      Credit_keeps(before, after, account_id, points) == after[account_id].points = before[account_id].points + points
      Bonus(account_id, points) ==
        \E any_points \in {0, 1, 2, 3, 4} :
          LET account_1 == Credit_more(account, account_id, points, any_points)
          IN /\ points \in 1..3
             /\ Credit_allowed(account, account_id, points)
             /\ Credit_keeps(account, account_1, account_id, points)
             /\ Check_allowed(account_1, account_id)
             /\ account' = account_1
    PART
    written = ->(spec) { spec.tap { |file| File.write(file, File.read(file).sub(bonus, text).sub(/^Credit_after\(.*\n/, "").gsub("Credit_more", "Credit_after")) } }
    result = check(written.call(bank(credit: "")))

    assert_equal 1, result.exit_code, result.lines.join("\n")
    assert_match(/: a call of Bonus breaks Account_1 after its part Credit, within 3 steps\./, result.lines.first)
    assert_equal 0, check(written.call(bank)).exit_code
  end

  # storefront's case: an action without values, with a condition. Its checks take no values either, or TLC can't read them. Its twin
  # never refuses, and is named for that.
  def test_an_action_without_values_is_checked
    spec = ->(condition) { bank.tap { |file| File.write(file, File.read(file).sub("Operations ==", "Tick ==\n  /\\ fresh:: #{condition}\n  /\\ UNCHANGED account\n\nOperations ==").sub("Operations ==\n", "Operations ==\n  \\/ Tick\n")) } }
    result = check(spec.call("account = <<>>"))

    assert_equal 0, result.exit_code, result.lines.join("\n")
    refute(saved(result)["never_refused"].any? { |one| one.include?("fresh") })
    assert_includes saved(check(spec.call("TRUE")))["never_refused"], "Bank.tla:37: fresh, in Tick"
  end

  # printfarm's question on #472: a read has no X_after, and its X_ensures was never checked. It is, of the state that it leaves as it was.
  def test_the_ensures_of_a_read_is_checked
    read = "Look_allowed(before, account_id) == not_found:: account_id \\in DOMAIN before\nLook_ensures(before, after, account_id) == LOOKED\n"
    spec = ->(looked) { bank.tap { |file| File.write(file, File.read(file).sub("Check_allowed(before", "#{read.sub("LOOKED", looked)}Check_allowed(before").sub("/\\ Check_allowed(account_1, account_id)", "/\\ Look_allowed(account_1, account_id)\n     /\\ Check_allowed(account_1, account_id)")) } }
    result = check(spec.call("after[account_id].points = 0"))

    assert_equal 1, result.exit_code
    assert_match(/: a call of Bonus breaks Look_ensures after its part Look, within 3 steps\./, result.lines.first)
    assert_equal 0, check(spec.call("after = before")).exit_code
  end

  # A condition with a label inside \/ gets no probe: Pinky can't tell whether it refused, and says so. Its twin has none.
  def test_a_condition_that_no_probe_is_about_is_named
    spec = bank.tap { |file| File.write(file, File.read(file).sub("/\\ not_found:: account_id \\in DOMAIN account\n", "/\\ not_found:: account_id \\in DOMAIN account\n  /\\ (small:: amount < 100) \\/ (large:: amount > 400)\n")) }
    said = check(spec).lines.join("\n")

    assert_match(%r{Pinky can't tell whether these conditions ever refused a call, since each is inside another condition, such as \\/ or IF, and not in a list of /\\:\n  .*spec/Bank\.tla:18: small, in Deposit\n  .*spec/Bank\.tla:18: large, in Deposit}, said)
    refute_match(/can't tell whether these conditions/, check(bank).lines.join("\n"))
  end

  # printfarm's question on #472: a rule of the spec that reads two variables was checked after the first part that changes one of them,
  # and never after a later one. A sale takes stock, then places the order, which stores 3 units for 2, and a check refuses it.
  STORE = <<~'TLA'
    ---- MODULE Shop ----
    EXTENDS Integers, TLC, Pinky
    CONSTANTS OrderIds, OrderIds_elsewhere, ItemIds, ItemIds_elsewhere, Sell_units
    ASSUME OrderIds \cap OrderIds_elsewhere = {}
    ASSUME ItemIds \cap ItemIds_elsewhere = {}
    ASSUME Sell_units \subseteq Int
    VARIABLES order, item
    ItemIds_given == DOMAIN item \cup ItemIds_elsewhere
    Init == order = <<>> /\ item = <<>>
    Stock(item_id) == item' = item @@ (item_id :> [left |-> 5]) /\ UNCHANGED order
    Take_allowed(before, item_id, units) ==
      /\ not_found:: item_id \in DOMAIN before
      /\ too_few:: before[item_id].left >= units
    Take_after(before, item_id, units) == [before EXCEPT ![item_id].left = @ - units]
    Place_allowed(before, order_id, units) == TRUE
    Place_after(before, order_id, units) == before @@ (order_id :> [units |-> PLACED])
    Check_allowed(before, order_id) == too_many:: before[order_id].units <= 2
    Sell(order_id, item_id, units) ==
      LET item_1 == Take_after(item, item_id, units)
          order_1 == Place_after(order, order_id, units)
      IN /\ invalid_input:: units \in 1..2
         /\ Take_allowed(item, item_id, units)
         /\ Place_allowed(order, order_id, units)
         /\ Check_allowed(order_1, order_id)
         /\ item' = item_1
         /\ order' = order_1
    Operations ==
      \/ \E item_id \in ItemIds \ DOMAIN item : Stock(item_id)
      \/ \E order_id \in OrderIds \ DOMAIN order, item_id \in ItemIds_given, units \in Sell_units : Sell(order_id, item_id, units)
    Environment == FALSE
    Next == Operations \/ Environment
    Within_steps == TLCGet("level") <= 3
    \* No order has more than 2 units, and no item less than none left.
    Fields == /\ \A order_id \in DOMAIN order : order[order_id].units <= 2
              /\ \A item_id \in DOMAIN item : item[item_id].left >= 0
    ====
  TLA

  def test_a_rule_that_reads_two_variables_is_checked_after_each_part
    write("spec/Shop.cfg", "INIT Init\nNEXT Next\nCONSTRAINT Within_steps\nCHECK_DEADLOCK FALSE\nINVARIANTS\n  Fields\n" \
                           "CONSTANTS\n  OrderIds = {o1}\n  OrderIds_elsewhere = {o0}\n  ItemIds = {i1}\n  ItemIds_elsewhere = {i0}\n  Sell_units = {0, 1, 2, 3}\n")
    result = check(write("spec/Shop.tla", STORE.sub("PLACED", "IF units = 2 THEN 3 ELSE units")))

    assert_equal 1, result.exit_code
    assert_match(/: a call of Sell breaks Fields after its part Place, within 3 steps\./, result.lines.first)
    assert_equal 0, check(write("spec/Shop.tla", STORE.sub("PLACED", "units"))).exit_code
  end

  # 0 and 501 are refused as :invalid_input. With only 1 and 2 to try, no call is, and the report names both conditions.
  def test_a_condition_that_never_refused_is_named
    result = check(bank(config: BANK_CFG.sub("Deposit_amount = {0, 1, 501}", "Deposit_amount = {1, 2}").sub("Bonus_points = {0, 1, 3, 4}", "Bonus_points = {1, 2}")))

    assert_equal 0, result.exit_code
    text = result.lines.join("\n")
    assert_match(%r{\nNo call was ever refused by these conditions\. Either the design never lets them refuse, or the values in .*spec/Bank\.cfg never go past them:\n  .*spec/Bank\.tla:16: invalid_input, in Deposit\n  .*spec/Bank\.tla:31: invalid_input, in Bonus\n},
                 text)
    # Within 3 steps, an account never gets more than 2 points, so the guards on them never refuse either.
    assert_equal ["Bank.tla:16: invalid_input, in Deposit", "Bank.tla:31: invalid_input, in Bonus", "Bank.tla:24: over, in Credit_allowed", "Bank.tla:27: too_many, in Check_allowed"],
                 saved(result)["never_refused"]

    # The twin tries 0 and 501, and 3 points, which over refuses. Only the check after Credit never refuses: over comes first.
    twin = check(bank)
    assert_equal 0, twin.exit_code
    assert_equal ["Bank.tla:27: too_many, in Check_allowed"], saved(twin)["never_refused"]
  end

  # RFC 0016: "the design was checked with at most 3, never with …". On both sides of 0: a limit below 0 is given one closer to 0.
  def test_a_limit_that_was_never_tried_is_named
    limits = "Most == 4 * 125\nLeast == -500\nLeast_tried == -3\n"
    spec = bank(config: "#{BANK_CFG}  Most = 2\n  Least <- Least_tried\n").tap { |file| File.write(file, File.read(file).sub("====", "#{limits}====")) }
    result = check(spec)

    assert_equal 0, result.exit_code
    assert_match(/\nThese limits were never tried, since .*Bank\.cfg gives them smaller numbers:\n  Most was checked as 2, never as 500, its value in the spec\.\n  Least was checked as -3, never as -500, its value in the spec\.\z/,
                 result.lines.join("\n"))
    assert_equal %w[Least Most], saved(result)["untried"]
    assert_equal [], saved(check(bank))["untried"]
  end

  # Sales captures a payment in its flow Pay, and the spec of Payments has that half of it in its environment. Capture stores what was
  # authorized, 3, where Pay(2) asks for 2. Every state that it stores keeps the requirements, so only the check of the part finds it.
  PAYMENTS = <<~'TLA'
    ---- MODULE Payments ----
    EXTENDS Integers, TLC, Pinky
    CONSTANTS PaymentIds, PaymentIds_elsewhere, Sales_Pay_amount
    ASSUME PaymentIds \cap PaymentIds_elsewhere = {}
    ASSUME Sales_Pay_amount \subseteq Int
    VARIABLES payment
    INSTANCE PaymentsRequirements
    PaymentIds_given == DOMAIN payment \cup PaymentIds_elsewhere
    Init == payment = <<>>
    Authorize(payment_id) == payment' = payment @@ (payment_id :> [authorized |-> 3, captured |-> 0])
    Capture_allowed(before, payment_id, amount) ==
      /\ not_found:: payment_id \in DOMAIN before
      /\ too_much:: amount <= before[payment_id].authorized
    Capture_after(before, payment_id, amount) == [before EXCEPT ![payment_id].captured = CAPTURED]
    Capture_ensures(before, after, payment_id, amount) == after[payment_id].captured = amount
    \* The part of Sales' flow Pay that this spec has the records of.
    Sales_Pay(payment_id, amount) ==
      LET payment_1 == Capture_after(payment, payment_id, amount)
      IN /\ Capture_allowed(payment, payment_id, amount)
         /\ payment' = payment_1
    Operations == \/ \E payment_id \in PaymentIds \ DOMAIN payment : Authorize(payment_id)
    Environment == \/ \E payment_id \in PaymentIds_given, amount \in Sales_Pay_amount : Sales_Pay(payment_id, amount)
    Next == Operations \/ Environment
    Within_steps == TLCGet("level") <= 3
    ====
  TLA

  SHOP = <<~RUBY
    module Payments
      extend Pinky::BoundedContext
      exposes :authorize
      exposes :capture, to: :flows
      class Authorized < Pinky::Event; end
      class Captured < Pinky::Event; field :amount, Integer; end
      class Payment < Pinky::Aggregate
        field :authorized, Integer
        field :captured, Integer
        evolve do
          creates(Authorized) { |_event| new(authorized: 3, captured: 0) }
          on(Captured) { |payment, event| payment.with(captured: event.amount) }
        end
      end
      class Authorize < Pinky::Operation
        creates Payment
        emits Authorized
        def decide(_input) = [Authorized.new]
      end
      class Capture < Pinky::Operation
        changes Payment
        emits Captured
        input { field :amount, Integer }
        def decide(_payment, input) = [Captured.new(amount: input.amount)]
      end
    end
    module Sales
      extend Pinky::BoundedContext
      exposes :pay
      class Pay < Pinky::Flow
        part Payments::Capture
      end
    end
  RUBY

  def test_pay_2_that_captures_3_is_found
    write("spec/PaymentsRequirements.tla", "---- MODULE PaymentsRequirements ----\nEXTENDS Integers\nVARIABLES payment\n" \
                                           "Captured == \\A id \\in DOMAIN payment : payment[id].captured <= payment[id].authorized\n====\n")
    write("spec/Payments.cfg", "INIT Init\nNEXT Next\nCONSTRAINT Within_steps\nCHECK_DEADLOCK FALSE\nINVARIANTS\n  Captured\n" \
                               "CONSTANTS\n  PaymentIds = {p1}\n  PaymentIds_elsewhere = {p0}\n  Sales_Pay_amount = {2, 3, 4}\n")
    modules = app(SHOP)
    result = check(write("spec/Payments.tla", PAYMENTS.sub("CAPTURED", "before[payment_id].authorized")), modules)

    assert_equal 1, result.exit_code
    assert_match(/: a call of Sales_Pay breaks Capture_ensures after its part Capture, within 3 steps\./, result.lines.first)

    assert_equal 0, check(write("spec/Payments.tla", PAYMENTS.sub("CAPTURED", "amount")), modules).exit_code
  end

  # Passes has a spec of its own, and Crossings uses it. TLC checks only the ASSUMEs of Crossings, and the _ensures of no action.
  PASSES = <<~'TLA'
    ---- MODULE Passes ----
    EXTENDS Integers, TLC
    CONSTANTS PassIds, PassIds_elsewhere, Cancel_refund
    ASSUME PassIds \cap PassIds_elsewhere = {}
    ASSUME Cancel_refund \subseteq Int
    VARIABLES pass
    PassIds_given == DOMAIN pass \cup PassIds_elsewhere
    Most == 5
    Most_tried == 9
    Init == pass = <<>>
    Sell(pass_id) == pass' = pass @@ (pass_id :> [rides |-> 2])
    Cancel(pass_id, refund) ==
      /\ not_found:: pass_id \in DOMAIN pass
      /\ pass' = [pass EXCEPT ![pass_id].rides = LEFT]
    Cancel_ensures(before, after, pass_id, refund) == after[pass_id].rides = 0
    Operations ==
      \/ \E pass_id \in PassIds \ DOMAIN pass : Sell(pass_id)
      \/ \E pass_id \in PassIds_given, refund \in Cancel_refund : Cancel(pass_id, refund)
    Environment == FALSE
    Next == Operations \/ Environment
    ====
  TLA
  CROSSINGS = <<~'TLA'
    ---- MODULE Crossings ----
    EXTENDS Integers, TLC, Pinky
    CONSTANTS SailingIds, SailingIds_elsewhere, Passes_PassIds, Passes_PassIds_elsewhere, Passes_Cancel_refund
    ASSUME SailingIds \cap SailingIds_elsewhere = {}
    ASSUME Passes_Cancel_refund \subseteq Int
    VARIABLES sailing, passes_pass
    Passes == INSTANCE Passes WITH pass <- passes_pass, PassIds <- Passes_PassIds, PassIds_elsewhere <- Passes_PassIds_elsewhere,
                Cancel_refund <- Passes_Cancel_refund
    SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere
    Most_tried == 2
    Init == sailing = <<>> /\ passes_pass = <<>>
    Schedule(sailing_id) == sailing' = sailing @@ (sailing_id :> [aboard |-> 0]) /\ UNCHANGED passes_pass
    Passes_Sell(pass_id) == Passes!Sell(pass_id) /\ UNCHANGED sailing
    Passes_Cancel(pass_id, refund) == Passes!Cancel(pass_id, refund) /\ UNCHANGED sailing
    Operations == \/ \E sailing_id \in SailingIds \ DOMAIN sailing : Schedule(sailing_id)
    Environment ==
      \/ \E pass_id \in Passes_PassIds \ DOMAIN passes_pass : Passes_Sell(pass_id)
      \/ \E pass_id \in Passes!PassIds_given, refund \in Passes_Cancel_refund : Passes_Cancel(pass_id, refund)
    Next == Operations \/ Environment
    Within_steps == TLCGet("level") <= 3
    ====
  TLA
  CROSSINGS_CFG = <<~CFG
    INIT Init
    NEXT Next
    CONSTRAINT Within_steps
    CHECK_DEADLOCK FALSE
    CONSTANTS
      SailingIds = {s1}
      SailingIds_elsewhere = {s0}
      Passes_PassIds = {p1}
      Passes_PassIds_elsewhere = {p0}
      Passes_Cancel_refund = {1, 2}
  CFG

  def crossings(left: "0", config: CROSSINGS_CFG)
    write("spec/Passes.tla", PASSES.sub("LEFT", left))
    write("spec/Passes.cfg", "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE\nCONSTANTS\n  PassIds = {p1}\n  PassIds_elsewhere = {p0}\n  Cancel_refund = {1}\n")
    write("spec/Crossings.cfg", config)
    write("spec/Crossings.tla", CROSSINGS)
  end

  # #498: TLC ran out of time in Passes_Cancel. Its pass ids come from Passes!PassIds_given, which reads Passes' own PassIds_elsewhere. That
  # one stands for Passes_PassIds_elsewhere by the INSTANCE … WITH, whose line is the one to lower, before the refunds, which are fewer.
  def test_the_values_to_lower_are_found_through_the_specs_that_a_spec_uses
    spec = crossings(config: CROSSINGS_CFG.sub("Passes_PassIds_elsewhere = {p0}", "Passes_PassIds_elsewhere = {p0, p8, p9}"))
    covered = "@!@!@STARTMSG 2201:0 @!@!@\nThe coverage statistics.\n@!@!@ENDMSG 2201 @!@!@\n" \
              "@!@!@STARTMSG 2772:0 @!@!@\n<Environment line 16, col 1 to line 16, col 11 of module Crossings (18 6 18 80)>: 1:900\n@!@!@ENDMSG 2772 @!@!@\n"
    design = TLA::Design.new(real_java, [], revision: nil)
    stopped = TLA::TLC::OutOfTime.new("TLC was stopped.", "give it fewer values.", messages: TLA::Messages.new(covered), processor: 300.0, timeout: 600)
    design.instance_variable_get(:@tlc).define_singleton_method(:check) { |*, **| raise stopped }
    config = Regexp.escape(path("spec/Crossings.cfg"))

    message = assert_no_answer(/\nThe actions that made the most moves: Passes_Cancel \(100%\)\.\n/) { design.check(spec) }
    assert_match(/\nNext: give fewer values to Passes_PassIds_elsewhere \(#{config}:9\) or Passes_Cancel_refund \(#{config}:10\), or lower the bound on steps in Within_steps /, message)
  end

  # Cancel keeps a ride when the refund is 2. Passes' own .cfg tries only 1, and Crossings tries 2.
  def test_an_imported_action_whose_ensures_breaks_for_a_value_that_this_spec_tries_is_found
    result = check(crossings(left: "IF refund = 2 THEN 1 ELSE 0"))

    assert_equal 1, result.exit_code
    assert_match(/: a call of Passes_Cancel breaks Passes!Cancel_ensures, within 3 steps\./, result.lines.first)
    assert_equal 0, check(crossings).exit_code
  end

  # chirp's case: another module's action that this spec takes whole has parts of its own. They are checked as in that module's spec, with
  # the values of this one. Cancel keeps a ride when the refund is 2, through its part Refund.
  def test_the_parts_of_an_action_taken_whole_are_checked
    parted = ->(left) do
      crossings.tap do
        passes = path("spec/Passes.tla")
        part = "Refund_allowed(before, pass_id, refund) == not_found:: pass_id \\in DOMAIN before\n" \
               "Refund_after(before, pass_id, refund) == [before EXCEPT ![pass_id].rides = #{left}]\n" \
               "Refund_ensures(before, after, pass_id, refund) == after[pass_id].rides = 0\n"
        cancel = "Cancel(pass_id, refund) ==\n  LET pass_1 == Refund_after(pass, pass_id, refund)\n  IN /\\ Refund_allowed(pass, pass_id, refund)\n     /\\ pass' = pass_1\n"
        File.write(passes, File.read(passes).sub(/^Cancel\(pass_id, refund\) ==\n.*?\n(?=Cancel_ensures)/m, "#{part}#{cancel}").sub(/^Cancel_ensures.*\n/, ""))
      end
    end
    result = check(parted.call("IF refund = 2 THEN 1 ELSE 0"))

    assert_equal 1, result.exit_code, result.lines.join("\n")
    assert_match(/: a call of Passes_Cancel breaks Passes!Refund_ensures after its part Passes!Refund, within 3 steps\./, result.lines.first)
    assert_equal 0, check(parted.call("0")).exit_code
  end

  # RFC 0016's case: with the same id in Passes_PassIds and Passes_PassIds_elsewhere, no id is unknown any more. Its twin is the pass above.
  def test_a_false_assume_of_a_spec_that_this_one_uses_is_no_answer
    assert_no_answer(%r{spec/Passes\.tla:4: this ASSUME is false with the values that .*spec/Crossings\.cfg gives\. TLC checks only the ASSUMEs of the spec that it runs}) do
      check(crossings(config: CROSSINGS_CFG.sub("Passes_PassIds_elsewhere = {p0}", "Passes_PassIds_elsewhere = {p1}")))
    end
  end

  # printfarm's question on #454: with Most <-[Passes] Most_tried, TLC reads Most_tried in Crossings, and not in Passes, when both have it.
  # Pinky does too, so it takes 2, and never Passes' 9, which would be larger than Most.
  def test_a_limit_of_a_spec_that_this_one_uses_is_read_where_tlc_reads_it
    result = check(crossings(config: "#{CROSSINGS_CFG}  Most <-[Passes] Most_tried\n"))

    assert_equal 0, result.exit_code
    assert_match(/\n  Most of Passes was checked as 2, never as 5, its value in the spec\.\z/, result.lines.join("\n"))
  end

  # A lift goes up one floor at a time, to the third at most, and is serviced at the top. That takes 5 steps, and the bound is 4: without
  # it, TLC sees every state, and Service runs. Its twin is serviced at a floor that the lift never reaches.
  LIFT = <<~'TLA'
    ---- MODULE Lift ----
    EXTENDS Integers, TLC
    CONSTANTS LiftIds, LiftIds_elsewhere
    ASSUME LiftIds \cap LiftIds_elsewhere = {}
    VARIABLES lift
    LiftIds_given == DOMAIN lift \cup LiftIds_elsewhere
    Init == lift = <<>>
    Install(lift_id) == lift' = lift @@ (lift_id :> [floor |-> 0])
    Up(lift_id) ==
      /\ not_found:: lift_id \in DOMAIN lift
      /\ at_top:: lift[lift_id].floor < 3
      /\ lift' = [lift EXCEPT ![lift_id].floor = @ + 1]
    Service(lift_id) ==
      /\ not_found:: lift_id \in DOMAIN lift
      /\ not_at_top:: lift[lift_id].floor = TOP
      /\ lift' = [lift EXCEPT ![lift_id].floor = 0]
    Operations ==
      \/ \E lift_id \in LiftIds \ DOMAIN lift : Install(lift_id)
      \/ \E lift_id \in LiftIds_given : Up(lift_id)
      \/ \E lift_id \in LiftIds_given : Service(lift_id)
    Environment == FALSE
    Next == Operations \/ Environment
    Within_steps == TLCGet("level") <= 4
    ====
  TLA

  def test_an_action_that_needs_more_steps_is_told_from_one_that_never_runs
    write("spec/Lift.cfg", "INIT Init\nNEXT Next\nCONSTRAINT Within_steps\nCHECK_DEADLOCK FALSE\nCONSTANTS\n  LiftIds = {l1}\n  LiftIds_elsewhere = {l0}\n")
    more = check(write("spec/Lift.tla", LIFT.sub("TOP", "3")))

    assert_equal 1, more.exit_code
    assert_match(/: no rule is broken, within 4 steps, but Service never ran\.\nService ran only in longer runs: it needs more steps\.\n/, more.lines.join("\n"))
    assert_equal "raise the bound in Within_steps, so that Service can run. Then run pnk spec again.", more.next_step

    never = check(write("spec/Lift.tla", LIFT.sub("TOP", "7")))
    assert_equal 1, never.exit_code
    assert_match(/but Service never ran\.\nService never ran in any state that the values of .*Lift\.cfg reach\. Either the design never allows it, or these values never let it run\./,
                 never.lines.join("\n"))
    assert_match(/\Agive Service values in .*Lift\.cfg with which it can run\. If it still never runs, correct the design\.\z/, never.next_step)
  end

  # Neighbours_change stands for calls that the spec doesn't describe: nothing is checked in it, and the report says so. Its twin has none.
  def test_neighbours_change_is_named_as_not_checked
    neighbours = "Neighbours_change == UNCHANGED account\n"
    spec = bank.tap { |file| File.write(file, File.read(file).sub("Operations ==", "#{neighbours}Operations ==").sub("Environment == FALSE", "Environment == \\/ Neighbours_change")) }
    said = "Neighbours_change stands for calls of other modules that this spec doesn't describe, so those calls aren't checked on the design."

    assert_includes check(spec).lines, said
    refute_includes check(bank).lines, said
  end

  # A call of another module that this spec's few values leave out may run in that module's own spec (#331).
  def test_a_call_of_another_module_that_never_ran_says_so
    result = check(crossings(config: CROSSINGS_CFG.sub("Passes_PassIds = {p1}", "Passes_PassIds = {}").sub("Passes_PassIds_elsewhere = {p0}", "Passes_PassIds_elsewhere = {}")))

    assert_equal 1, result.exit_code
    assert_match(/\nPasses_Sell, Passes_Cancel are calls of another module\. This spec tries only a few values for those, so they may run in that module's own spec\./,
                 result.lines.join("\n"))
  end
end
