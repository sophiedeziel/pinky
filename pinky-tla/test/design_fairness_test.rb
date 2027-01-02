# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# What pnk spec says of a rule about a run (RFC 0030, rules 5 and 6 of #445). A rule that holds names the fairness of Spec, which Pinky
# doesn't compare with the code. A P ~> Q whose P no run reaches checked nothing, and is exit code 1. A payment is authorized, and
# then settled: each TLC run here has 3 states.
class DesignFairnessTest < Minitest::Test
  include Programs

  SPEC = <<~'TLA'
    ---- MODULE Payments ----
    EXTENDS Integers, TLC
    CONSTANTS PaymentIds, PaymentIds_elsewhere
    ASSUME PaymentIds \cap PaymentIds_elsewhere = {}
    VARIABLES payment
    PaymentIds_given == DOMAIN payment \cup PaymentIds_elsewhere
    Init == payment = <<>>
    Authorize(payment_id) == payment' = payment @@ (payment_id :> [status |-> "pending"])
    Settle(payment_id) ==
      /\ not_found:: payment_id \in DOMAIN payment
      /\ not_pending:: payment[payment_id].status = "pending"
      /\ payment' = [payment EXCEPT ![payment_id].status = "settled"]
    Operations ==
      \/ \E payment_id \in PaymentIds \ DOMAIN payment : Authorize(payment_id)
      \/ \E payment_id \in PaymentIds_given : Settle(payment_id)
    Environment == FALSE
    Next == Operations \/ Environment
    Spec == Init /\ [][Next]_payment
              /\ \A id \in PaymentIds : WF_payment(Settle(id)
                                                   /\ Next)
    Status(id) == IF id \in DOMAIN payment THEN payment[id].status ELSE "none"
    Leads(id, to) == (Status(id) = "pending") ~> (Status(id) = to)
    Wrap(F) == F
    RULES====
  TLA
  SETTLES = "Settles == \\A id \\in PaymentIds : (Status(id) = \"pending\") ~> (Status(id) = \"settled\")"
  UNDER = "\\A id \\in PaymentIds : WF_payment(Settle(id) /\\ Next)"

  def payments(rules, spec: "SPECIFICATION Spec", fair: true)
    write("spec/Payments.cfg", "#{spec}\nCHECK_DEADLOCK FALSE\nPROPERTIES\n#{rules.map { |one| "  #{one[/\A\w+/]}\n" }.join}" \
                               "CONSTANTS\n  PaymentIds = {p1}\n  PaymentIds_elsewhere = {p0}\n")
    text = SPEC.sub("RULES", rules.map { |one| "#{one}\n" }.join)
    write("spec/Payments.tla", fair ? text : text.sub(/ +\/\\ \\A id \\in PaymentIds : WF_payment\(Settle\(id\)\n +\/\\ Next\)\n/, ""))
  end

  def check(spec) = TLA::Design.new(real_java, [], revision: "1111111111111111111111111111111111111111").check(spec)
  def saved(result) = JSON.parse(result.saved)
  def said(result) = result.lines.drop(1).join("\n")

  # Rule 5. The fairness is written over two lines in the spec, and on one in the result.
  def test_a_rule_about_a_run_that_holds_names_the_fairness_it_holds_under
    result = check(payments([SETTLES]))

    assert_equal 0, result.exit_code, result.lines.join("\n")
    assert_equal "Settles holds, under #{UNDER}. Pinky hasn't checked that fairness against the app.", said(result)
    assert_equal({ "Settles" => [UNDER] }, saved(result)["fairness"])
  end

  # Its twins: a rule that holds with no fairness, in a Spec without any, or with a .cfg that runs Init and Next alone. A rule about a
  # state says nothing of fairness: DesignTest has its line.
  def test_a_rule_about_a_run_without_fairness_says_so
    kept = "Kept == \\A id \\in PaymentIds : (Status(id) = \"pending\") ~> (Status(id) \\in {\"pending\", \"settled\"})"
    [{ fair: false }, { spec: "INIT Init\nNEXT Next" }].each do |given|
      result = check(payments([kept], **given))

      assert_equal 0, result.exit_code, given
      assert_equal "Kept holds, with no fairness.", said(result), given
      assert_equal({ "Kept" => [] }, saved(result)["fairness"])
    end
  end

  # Rule 6. No payment is ever refunded, so each of these holds in TLC and checks nothing. The last one is about ids that are never
  # authorized: the check keeps the rule's \A. Its twin is Settles, above, whose P is reached.
  def test_a_p_that_no_run_reaches_checked_nothing
    { "Refunded == \\A id \\in PaymentIds : (Status(id) = \"refunded\") ~> (Status(id) = \"settled\")" => "Status(id) = \"refunded\"",
      "Refunded == (\\E id \\in DOMAIN payment : payment[id].status = \"refunded\") ~> (payment = <<>>)" => "\\E id \\in DOMAIN payment : payment[id].status = \"refunded\"",
      "Refunded == \\A id \\in PaymentIds_elsewhere : (Status(id) = \"pending\") ~> (Status(id) = \"settled\")" => "Status(id) = \"pending\"" }.each do |rule, premise|
      spec = payments([rule])
      result = check(spec)

      assert_equal 1, result.exit_code, rule
      assert_equal ["#{spec}:#{SPEC.lines.size}: Refunded checked nothing: no run of the design reaches #{premise}."], result.lines, rule
      assert_equal "make sure an action can reach it, or give #{path("spec/Payments.cfg")} values that do. If it can never happen, remove the rule.", result.next_step
      assert_equal [1, ["Refunded"], []], saved(result).values_at("exit_code", "checked_nothing", "broken")
      TLA::Saved.write(spec, result.saved)
      refute_predicate TLA::Saved.of(spec, revision: "1111111111111111111111111111111111111111"), :pass?
    end
  end

  # A P ~> Q through a definition with its arguments, and through a parameter, is checked too. <>P needs no such check: a P that is never
  # true breaks it.
  def test_the_check_follows_definitions_and_leaves_eventually_alone
    spec = payments(["Via == \\A id \\in PaymentIds : Leads(id, \"settled\") /\\ Wrap(\\A other \\in PaymentIds_elsewhere : Leads(other, \"settled\"))",
                     "Refunds == <>(\\E id \\in DOMAIN payment : payment[id].status = \"refunded\")"])
    checks = TLA::Design::Checks.new(TLA::Reader.new(real_java).read(spec), rules: [], bound: nil, leads_to: %w[Via Refunds])
    assert_equal %w[Via Via], checks.reaches.map(&:rule)
    written = checks.reaches.map { |one| checks.text[/^#{one.invariant} == (.*)$/, 1] }
    # \A reaches as far right as it can, so Wrap(…) is inside the first one.
    assert_equal ["\\A id \\in PaymentIds : ~(((Status((id))) = (\"pending\")))",
                  "\\A id \\in PaymentIds : \\A other \\in PaymentIds_elsewhere : ~(((Status((other))) = (\"pending\")))"], written

    result = check(spec)
    assert_equal 1, result.exit_code
    assert_match(/: one of Via, Refunds is broken, with every state: this run never gets there\./, result.lines.first)
  end

  # A LET around a P ~> Q: the check would have to write its definitions too, so it is no answer, and never left out.
  def test_a_p_inside_a_let_is_no_answer
    rule = "Later == LET Pending(id) == Status(id) = \"pending\" IN \\A id \\in PaymentIds : Pending(id) ~> (Status(id) = \"settled\")"
    assert_no_answer(/Payments\.tla:#{SPEC.lines.size}: Pinky can't look for a run that reaches what comes before ~> in Later, since it is inside a LET\.\n/) { check(payments([rule])) }
  end
end
