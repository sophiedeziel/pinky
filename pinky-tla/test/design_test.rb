# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# pnk spec on a design that has no code yet (RFC 0016, "Checking a spec", #180): a rule that breaks is shown with its run, an action
# that never ran is named, and what would make TLC check something else than the spec is no answer. Each case has its twin.
class DesignTest < Minitest::Test
  include Programs

  # A ferry: a sailing is scheduled, people board it, and it departs. FULL keeps a place for everyone aboard.
  FULL = "  /\\ full:: sailing[sailing_id].aboard + passengers <= sailing[sailing_id].capacity\n"
  SPEC = <<~'TLA'
    ---- MODULE Ferry ----
    EXTENDS Integers, TLC, Pinky
    CONSTANTS SailingIds, SailingIds_elsewhere, Board_passengers
    ASSUME SailingIds \cap SailingIds_elsewhere = {}
    ASSUME Board_passengers \subseteq Int
    VARIABLES sailing
    INSTANCE FerryRequirements

    SailingIds_given == DOMAIN sailing \cup SailingIds_elsewhere

    Init == sailing = <<>>

    Schedule(sailing_id) == sailing' = sailing @@ (sailing_id :> [name |-> "Morning", capacity |-> 2, aboard |-> 0, status |-> "boarding"])

    Board(sailing_id, passengers) ==
      /\ not_found:: sailing_id \in DOMAIN sailing
      /\ not_boarding:: sailing[sailing_id].status = "boarding"
    FULL  /\ sailing' = [sailing EXCEPT ![sailing_id].aboard = @ + passengers]

    Depart(sailing_id) ==
      /\ not_found:: sailing_id \in DOMAIN sailing
      /\ not_boarding:: sailing[sailing_id].status = "boarding"
      /\ sailing' = [sailing EXCEPT ![sailing_id].status = "departed"]

    Operations ==
      \/ \E sailing_id \in SailingIds \ DOMAIN sailing : Schedule(sailing_id)
      \/ \E sailing_id \in SailingIds_given, passengers \in Board_passengers : Board(sailing_id, passengers)
      \/ \E sailing_id \in SailingIds_given : Depart(sailing_id)

    Environment == FALSE

    Next == Operations \/ Environment

    Within_steps == TLCGet("level") <= 4

    MORE====
  TLA
  REQUIREMENTS = <<~'TLA'
    ---- MODULE FerryRequirements ----
    EXTENDS Pinky
    VARIABLES sailing
    \* Nobody boards beyond the capacity.
    Room == \A id \in DOMAIN sailing : sailing[id].aboard <= sailing[id].capacity
    \* Every sailing has a name.
    Named == \A id \in DOMAIN sailing : ~Blank(sailing[id].name)
    MORE====
  TLA
  CONFIG = <<~CFG
    INIT Init
    NEXT Next
    CONSTRAINT Within_steps
    CHECK_DEADLOCK FALSE
    INVARIANTS
      Room
      Named
    CONSTANTS
      SailingIds = {s1}
      SailingIds_elsewhere = {s0}
      Board_passengers = {1, 2}
  CFG
  # Some sailing departs in the end.
  DEPARTS = "Departs == <>(\\E id \\in DOMAIN sailing : sailing[id].status = \"departed\")\n"

  # The spec as SPEC has it, with `full`, `more` after its definitions and `with` after the .cfg's lines. A block changes the texts.
  def ferry(full: FULL, more: "", required: "", config: CONFIG, with: "")
    spec = write("spec/Ferry.tla", SPEC.sub("FULL", full).sub("MORE", more))
    write("spec/FerryRequirements.tla", REQUIREMENTS.sub("MORE", required))
    write("spec/Ferry.cfg", "#{config}#{with}")
    spec
  end

  def check(spec, revision: "1111111111111111111111111111111111111111") = TLA::Design.new(real_java, [], revision:).check(spec)

  def saved(result) = JSON.parse(result.saved)

  def test_a_design_whose_rules_hold_passes_and_says_what_it_depends_on
    result = check(ferry)

    assert_equal 0, result.exit_code
    assert_match(/\A#{Regexp.escape(path("spec/Ferry.tla"))}: no rule is broken, and every action ran, within 4 steps\. TLC saw \d+ states\.\z/, result.lines.join("\n"))
    assert_equal "commit #{path("spec/Ferry.result.json")} with the spec.", result.next_step
    assert_equal({ "format" => 1, "spec" => "Ferry", "exit_code" => 0, "broken" => [], "never_ran" => [], "never_refused" => [], "untried" => [], "checked_nothing" => [], "fairness" => {}, "steps" => 4,
                   "pinky" => "1111111111111111111111111111111111111111" },
                 saved(result).except("states", "files"))
    assert_equal %w[Ferry.cfg Ferry.tla FerryRequirements.tla], saved(result)["files"].keys
    # The same files and the same build give the same text.
    assert_equal result.saved, check(ferry).saved
  end

  def test_a_broken_rule_is_shown_with_the_shortest_run_that_breaks_it
    result = check(ferry(full: ""))

    assert_equal 1, result.exit_code
    text = result.lines.join("\n")
    assert_match(/: Room is broken, within 4 steps\. The shortest run that breaks it:\n  1\. Init\n       sailing = <<>>\n  2\. Schedule\n/, text)
    assert_match(/  4\. Board\n       sailing = \( s1 :> \[ name \|-> "Morning", capacity \|-> 2, aboard \|-> 3, status \|-> "boarding" \] \)\z/, text)
    assert_equal "change Board so that it refuses this, or change Room. Then run pnk spec again.", result.next_step
    assert_equal [1, ["Room"], []], saved(result).values_at("exit_code", "broken", "never_ran")
  end

  # Its twin with the guard is the pass above. With values that the guard always refuses, Board never runs, and TLC says "no error".
  # Without the bound, TLC sees every state, and Board still never runs: it doesn't need more steps.
  def test_an_action_that_never_ran_is_named
    result = check(ferry(config: CONFIG.sub("Board_passengers = {1, 2}", "Board_passengers = {3}")))

    assert_equal 1, result.exit_code
    assert_match(/: no rule is broken, within 4 steps, but Board never ran\.\nBoard never ran in any state that the values of .*Ferry\.cfg reach\. Either the design never allows it, or these values never let it run\./,
                 result.lines.join("\n"))
    assert_match(/\Agive Board values in .*Ferry\.cfg with which it can run\. If it still never runs, correct the design\.\z/, result.next_step)
    assert_equal [1, [], ["Board"]], saved(result).values_at("exit_code", "broken", "never_ran")
    assert_equal 0, check(ferry(config: CONFIG.sub("Board_passengers = {1, 2}", "Board_passengers = {3, 1}"))).exit_code
  end

  def test_a_spec_that_sany_refuses_is_no_answer
    assert_no_answer(/SANY can't read .*Ferry\.tla/) { check(ferry(more: "Broken == (\n")) }
    assert_no_answer(/Pinky doesn't read this part of TLA\+:\n  .*Ferry\.tla:\d+: AXIOM, which TLC never checks/) { check(ferry(more: "AXIOM 1 = 2\n")) }
    assert_equal 0, check(ferry(more: "ASSUME 1 = 1\n")).exit_code
  end

  def test_a_cfg_that_would_check_something_else_is_no_answer
    { "VIEW sailing" => /VIEW sailing would change what TLC checks/, "SYMMETRY Room" => /SYMMETRY Room would change what TLC checks/,
      "ACTION_CONSTRAINT Room" => /ACTION_CONSTRAINT Room would change what TLC checks/, "CONSTRAINT Within_steps" => /a second CONSTRAINT, Within_steps,/,
      "CONSTANTS\n  Board <- Depart" => /Board is a definition, and the \.cfg may put only a smaller number in the place of a limit/,
      "CONSTANTS\n  Room <- Named" => /Room is no constant of Ferry\.tla, so TLC would put something else in its place/,
      "CHECK_DEADLOCK TRUE" => /CHECK_DEADLOCK TRUE would count an app that can stop as a mistake/,
      "PROPERTY Within_steps" => /Within_steps isn't a rule of Ferry\.tla or of FerryRequirements\.tla/ }.each do |line, words|
      assert_no_answer(words) { check(ferry(with: "#{line}\n")) }
    end
    # A limit may be smaller, and nothing else that isn't a constant may be given a value.
    assert_no_answer(/Within_steps is a definition, and the \.cfg may put only a smaller number in the place of a limit/) { check(ferry(with: "CONSTANTS\n  Within_steps = 3\n")) }
    assert_equal 0, check(ferry(with: "CONSTANTS\n  Most = 2\n", more: "Most == 4 * 125\n")).exit_code
    # printfarm's case on #454: with Cap = 9, aboard <= Cap holds where the spec's own Cap == 2 breaks it. Its twin: a smaller one.
    room = ->(line) { check(ferry(full: "  /\\ full:: sailing[sailing_id].aboard + passengers <= 3\n", more: "Cap == 2\nUnder == \\A id \\in DOMAIN sailing : sailing[id].aboard <= Cap\n",
                                  config: CONFIG.sub("  Named\n", "  Named\n  Under\n").sub("CONSTANTS\n", "CONSTANTS\n#{line}")).tap { |spec| File.write(spec, File.read(spec).sub("capacity |-> 2", "capacity |-> 3")) }) }
    assert_equal ["Under"], saved(room.call("")).fetch("broken")
    assert_no_answer(/Cap is a definition, and the \.cfg may put only a smaller number in the place of a limit, such as MaxKey\. 9 isn't between 0 and its own 2\./) { room.call("  Cap = 9\n") }
    assert_equal ["Under"], saved(room.call("  Cap = 1\n")).fetch("broken")
    # A limit below 0 is given one closer to 0, through a definition, as pnk export tla writes it.
    low = "Low == -500\nLow_tried == -3\nLow_wrong == 3\n"
    assert_equal 0, check(ferry(with: "CONSTANTS\n  Low <- Low_tried\n", more: low)).exit_code
    assert_no_answer(/3 isn't between 0 and its own -500/) { check(ferry(with: "CONSTANTS\n  Low <- Low_wrong\n", more: low)) }
    # TLC would start from another state, or play other steps.
    assert_no_answer(/Ferry\.cfg doesn't say INIT Init and NEXT Next, or SPECIFICATION Spec, and nothing else/) { check(ferry(config: CONFIG.sub("NEXT Next", "NEXT Operations"))) }
    assert_no_answer(/doesn't say INIT Init and NEXT Next, or SPECIFICATION Spec/) { check(ferry(config: CONFIG.sub("INIT Init\n", ""))) }
    assert_no_answer(/SailingIds <- Board isn't a definition of Ferry\.tla without parameters/) { check(ferry(config: CONFIG.sub("SailingIds = {s1}", "SailingIds <- Board"))) }
    assert_equal 0, check(ferry(config: CONFIG.sub("SailingIds = {s1}", "SailingIds <- Two"), more: "Two == {\"s1\", \"s2\"}\n")).exit_code
  end

  # tickoff's case on #209: with such a constraint, a rule that breaks at 3 aboard passes. Its twin is the bound of the export.
  def test_a_constraint_that_isnt_a_bound_on_steps_is_no_answer
    hiding = CONFIG.sub("CONSTRAINT Within_steps", "CONSTRAINT Fewer")
    assert_no_answer(/the CONSTRAINT Fewer can cut out the state that breaks a rule/) do
      check(ferry(full: "", config: hiding, more: "Fewer == \\A id \\in DOMAIN sailing : sailing[id].aboard < 3\n"))
    end
    assert_equal 1, check(ferry(full: "")).exit_code
  end

  def test_a_rule_that_the_cfg_doesnt_list_is_no_answer
    assert_no_answer(%r{doesn't list these rules, so TLC wouldn't check them:\n  .*spec/FerryRequirements\.tla:5: Room\n}) { check(ferry(config: CONFIG.sub("  Room\n", ""))) }
  end

  def test_requirements_that_the_spec_doesnt_use_are_no_answer
    assert_no_answer(/Ferry\.tla doesn't use FerryRequirements\.tla, which is beside it/) do
      check(ferry(config: CONFIG.sub(/INVARIANTS\n  Room\n  Named\n/, "")).tap { |spec| File.write(spec, File.read(spec).sub("INSTANCE FerryRequirements\n", "")) })
    end
  end

  # A narrower Spec hides a mistake: TLC would play it, and the comparison with the code reads Next. Its twin adds only fairness.
  def test_a_narrower_spec_is_no_answer
    whole = CONFIG.sub("INIT Init\nNEXT Next\n", "SPECIFICATION Spec\n")
    assert_no_answer(/Spec isn't Init \/\\ \[\]\[Next\]_vars/) { check(ferry(config: whole, full: "", more: "Spec == Init /\\ [][Next /\\ \\A id \\in DOMAIN sailing' : sailing'[id].aboard <= 2]_sailing\n")) }
    assert_equal 0, check(ferry(config: whole, more: "Spec == Init /\\ [][Next]_sailing /\\ WF_sailing(Next)\n")).exit_code
  end

  # With a bound of four steps, a run that stops before the sailing departs looks the same as one that departs later. So "eventually"
  # is checked again with every state, and without fairness it is broken. With fairness, the same rule holds.
  def test_eventually_is_checked_with_every_state
    listed = "PROPERTIES\n  Departs\n"
    result = check(ferry(required: DEPARTS, with: listed))

    assert_equal 1, result.exit_code
    assert_match(/: Departs is broken, with every state: this run never gets there\.\n  1\. Init\n/, result.lines.join("\n"))
    assert_match(/Nothing changes from here on\.\z/, result.lines.join("\n"))
    assert_match(/\Asay in Spec which actions have to happen, with fairness/, result.next_step)

    fair = check(ferry(required: DEPARTS, config: CONFIG.sub("INIT Init\nNEXT Next\n", "SPECIFICATION Spec\n"), with: listed, more: "Spec == Init /\\ [][Next]_sailing /\\ WF_sailing(Next)\n"))
    assert_equal 0, fair.exit_code, fair.lines.join("\n")
    assert_equal [", and every state for Departs.", "Departs holds, under WF_sailing(Next). Pinky hasn't checked that fairness against the app."],
                 [fair.lines.first[/, and every state for Departs\.\z/], fair.lines.last]
  end

  # A payment waits at most five times, and then nothing can settle it. With a bound of five steps, TLC finds no run that is stuck, since
  # it never sees the end of the wait (RFC 0016). Without the bound, it does. Its twin can settle after any wait.
  PAYMENTS = <<~'TLA'
    ---- MODULE Payments ----
    EXTENDS Integers, TLC
    CONSTANTS PaymentIds, PaymentIds_elsewhere
    ASSUME PaymentIds \cap PaymentIds_elsewhere = {}
    VARIABLES payment
    INSTANCE PaymentsRequirements
    PaymentIds_given == DOMAIN payment \cup PaymentIds_elsewhere
    Init == payment = <<>>
    Authorize(payment_id) == payment' = payment @@ (payment_id :> [waited |-> 0, status |-> "pending"])
    Wait(payment_id) ==
      /\ not_found:: payment_id \in DOMAIN payment
      /\ not_pending:: payment[payment_id].status = "pending"
      /\ too_late:: payment[payment_id].waited < 5
      /\ payment' = [payment EXCEPT ![payment_id].waited = @ + 1]
    Settle(payment_id) ==
      /\ not_found:: payment_id \in DOMAIN payment
      /\ not_pending:: payment[payment_id].status = "pending"
    LATE  /\ payment' = [payment EXCEPT ![payment_id].status = "settled"]
    Operations ==
      \/ \E payment_id \in PaymentIds \ DOMAIN payment : Authorize(payment_id)
      \/ \E payment_id \in PaymentIds_given : Wait(payment_id)
      \/ \E payment_id \in PaymentIds_given : Settle(payment_id)
    Environment == FALSE
    Next == Operations \/ Environment
    Spec == Init /\ [][Next]_payment /\ WF_payment(Next)
    Within_steps == TLCGet("level") <= 5
    ====
  TLA

  def test_a_payment_that_is_stuck_after_five_steps_is_found
    write("spec/PaymentsRequirements.tla", "---- MODULE PaymentsRequirements ----\nVARIABLES payment\n" \
                                           "Settles == <>(\\E id \\in DOMAIN payment : payment[id].status = \"settled\")\n====\n")
    write("spec/Payments.cfg", "SPECIFICATION Spec\nCONSTRAINT Within_steps\nCHECK_DEADLOCK FALSE\nPROPERTIES\n  Settles\nCONSTANTS\n  PaymentIds = {p1}\n  PaymentIds_elsewhere = {p0}\n")
    spec = write("spec/Payments.tla", PAYMENTS.sub("LATE", "  /\\ too_late:: payment[payment_id].waited < 5\n"))
    stuck = check(spec)

    assert_equal 1, stuck.exit_code
    assert_match(/: Settles is broken, with every state: this run never gets there\.\n  1\. Init\n.*  2\. Authorize\n.*  7\. Wait\n/m, stuck.lines.join("\n"))
    assert_equal 0, check(write("spec/Payments.tla", PAYMENTS.sub("LATE", ""))).exit_code
  end

  def test_a_text_that_tlc_counts_in_another_way_is_no_answer
    assert_no_answer(/Ferry\.tla:\d+: a text has U\+1F6A2\. TLC counts such a character in another way than Ruby.*A comment with quotes in it can cause this too\./) do
      check(ferry(more: "Ship == \"\u{1F6A2}\"\n"))
    end
    assert_equal 0, check(ferry(more: "Ship == \"\u00E9\"\n")).exit_code
  end

  # #135: Blank means what it means in Ruby, with every character that [[:space:]] matches.
  def test_blank_is_the_meaning_of_pinky
    assert_equal 1, check(ferry(more: "", required: "").tap { |spec| File.write(spec, File.read(spec).sub('"Morning"', "\"\u3000\"")) }).exit_code
    assert_equal 0, check(ferry.tap { |spec| File.write(spec, File.read(spec).sub('"Morning"', "\"\u200B\"")) }).exit_code
  end

  # TLC as Design runs it, stopped at its time with these messages, which come in the form of TLC 1.8.0 (TLCTest::STOPPED). `coverage` has
  # the moves of each branch of Operations, by its line.
  def out_of_time(spec, coverage, processor: 100.0)
    progress = "Progress(4) at 2027-01-01 05:30:29: 5,126,711 states generated (477,335 s/min), 35,481 distinct states found (0 ds/min), 22,026 states left on queue."
    covered = coverage.map { |line, moves| [2772, "<Operations line #{line}, col 1 to line #{line}, col 10 of module Ferry (#{line} 6 #{line} 60)>: 1:#{moves}"] }
    text = [[2200, progress], [2201, "The coverage statistics at 2027-01-01 05:30:29."], *covered].map { |code, said| "@!@!@STARTMSG #{code}:0 @!@!@\n#{said}\n@!@!@ENDMSG #{code} @!@!@\n" }
    design = TLA::Design.new(real_java, [], revision: nil)
    stopped = TLA::TLC::OutOfTime.new("TLC was stopped.", "give it fewer values.", messages: TLA::Messages.new(text.join), processor:, timeout: 600)
    design.instance_variable_get(:@tlc).define_singleton_method(:check) { |*, **| raise stopped }
    assert_no_answer(/\A#{Regexp.escape(spec)}: TLC was stopped after 600 s, before it had an answer\. It got #{processor.round} s of processor time in those 600 s\.\n/) { design.check(spec) }
  end

  # #498: TLC ran out of time. It says how far it got, which action made the most moves, and which values to lower first, by their line.
  def test_a_spec_that_runs_out_of_time_names_the_values_to_lower
    spec = ferry
    message = out_of_time(spec, { 28 => 9_000, 27 => 500, 29 => 500 })

    assert_match(/\nOther programs had the rest of the processor, so TLC got less done than it could\.\n/, message)
    assert_match(/\nAt its last count, it had reached step 4 of the 4 that Within_steps allows, with 35,481 states found, and 22,026 whose moves it hadn't tried yet\.\n/, message)
    assert_match(/\nThe actions that made the most moves: Board \(90%\)\.\n/, message)
    assert_match(/\nNext: give fewer values to Board_passengers \(#{Regexp.escape(path("spec/Ferry.cfg"))}:11\), or lower the bound on steps in Within_steps \(#{Regexp.escape(spec)}:35\)\. Then run pnk spec again\.\z/, message)
  end

  # Its twin: Schedule made most moves, and its only values, SailingIds, are one already. So only the steps are left to lower.
  def test_a_spec_that_runs_out_of_time_in_an_action_with_one_value_names_the_steps
    spec = ferry
    message = out_of_time(spec, { 27 => 9_500, 28 => 250, 29 => 250 }, processor: 590.0)

    refute_match(/Other programs/, message)
    assert_match(/\nThe actions that made the most moves: Schedule \(95%\)\.\n/, message)
    assert_match(/\nNext: lower the bound on steps in Within_steps \(#{Regexp.escape(spec)}:35\)\. Then run pnk spec again\.\z/, message)
  end

  # With two sailings, Schedule has two values too. Those of the action with the most moves come first.
  def test_the_values_of_the_action_with_the_most_moves_come_first
    two = -> { ferry(config: CONFIG.sub("SailingIds = {s1}", "SailingIds = {s1, s2}")) }
    board = out_of_time(spec = two.call, { 28 => 6_000, 27 => 3_000, 29 => 1_000 })
    schedule = out_of_time(two.call, { 27 => 6_000, 28 => 3_000, 29 => 1_000 })
    config = Regexp.escape(path("spec/Ferry.cfg"))

    assert_match(/\nNext: give fewer values to Board_passengers \(#{config}:11\) or SailingIds \(#{config}:9\), or lower the bound on steps in Within_steps \(#{Regexp.escape(spec)}:35\)\./, board)
    assert_match(/\nNext: give fewer values to SailingIds \(#{config}:9\) or Board_passengers \(#{config}:11\), or lower/, schedule)
  end

  def test_without_a_revision_the_result_is_saved_and_never_counts
    result = check(ferry, revision: nil)

    assert_equal 0, result.exit_code
    assert_match(/pnk check --strict won't count this result: this Pinky is neither a release nor a Git checkout without changes/, result.lines.join("\n"))
    assert_match(/\Ainstall a release of Pinky from RubyGems, or Pinky from Git, unchanged/, result.next_step)
    assert_nil saved(result)["pinky"]
  end
end
