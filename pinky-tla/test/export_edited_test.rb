# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# A person changed the other spec by hand, or its .cfg. The export takes all of it, or refuses it with its file: what it skipped would be
# missed by nobody. Each edit comes with its right twin.
class ExportEditedTest < Minitest::Test
  include Connected

  RULES = "INVARIANTS\n  Fields\n  Pass_1\n"
  TRIED = /^  TopUp_rides = .*$/
  def desk(tla: {}, cfg: {}, changes: {}) = exports("Passes::Pass", "Desk::Till", changes:, edits: { "Passes.tla" => tla, "Passes.cfg" => cfg })

  def test_every_form_of_a_rule_in_the_cfg_is_read
    real_java
    ["INVARIANTS Fields Pass_1\n", "INVARIANT Fields\nINVARIANT\tPass_1\n", "INVARIANTS\n  \\* mine\n  Fields\n\tPass_1\n",
     "INVARIANTS\n  Fields\n  \\* see (* here\n  Pass_1\n  \\* and *)\n", "INVARIANTS (* not (* yet *) Pass_2 *) Fields Pass_1\n", "INVARIANT Fields INVARIANT Pass_1\n",
     "INVARIANTS\n  Fields\n\n  Pass_1 \\* never below zero\n", "INVARIANTS Fields \\* mine\r  Pass_1\n"].each do |form|
      assert_match(/^INVARIANTS\n(?:  \w+\n)*  Passes_Pass_1\n/, desk(cfg: { RULES => form }).cfg, form)
    end
    ["INVARIANTS\n  Fields\n  \\* Pass_1\n", "INVARIANTS\n  Fields\n  (* off: Pass_1 *)\n"].each { |off| refute_match(/Passes_Pass_1/, desk(cfg: { RULES => off }).cfg, off) }
    message = assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: it names Pass_9, which spec/Passes\.tla doesn't define\.\nNext: take it out there, or define it in spec/Passes\.tla\.}) { desk(cfg: { RULES => "INVARIANTS\n  Fields\n  Pass_9\n" }) }

    assert_equal "  Pass_9", File.readlines(path("spec/Passes.cfg"), chomp: true).fetch(message[/cfg:(\d+)/, 1].to_i - 1)
    assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: it names Few, which spec/Passes\.tla doesn't define\.\nNext: name another one there}) { desk(cfg: { /^  TopUp_rides <?[-=] .*/ => "  TopUp_rides <- Few" }) }
    assert_no_answer(%r{spec/Passes\.cfg:\d+: Pinky can't read "," there}) { desk(cfg: { RULES => "INVARIANTS Fields, Pass_1\n" }) }
  end

  def test_what_only_the_other_cfg_has_checked_is_named
    real_java
    up = { "\n====" => "\nUp == [][\\A id \\in DOMAIN pass : pass'[id].rides >= pass[id].rides - 1]_pass\n\n====" }
    export = desk(tla: up, cfg: { RULES => "#{RULES}PROPERTY Up\n" })

    assert_equal ["spec/Passes.cfg has PROPERTY Up, which isn't checked here."], export.notes
    assert_includes export.tla, "\\* spec/Passes.cfg has PROPERTY Up, which isn't checked here."
    assert_empty desk.notes
    # Desk has no holders, so it can't check their rule.
    rich = exports("Passes::Holder", "Desk::Till", changes: RICH)

    assert_equal ["spec/Passes.cfg has INVARIANT Holder_1, which isn't checked here."], rich.notes
    refute_match(/Holder_1$/, rich.cfg)
  end

  def test_a_range_is_read_and_what_is_not_tried_of_it_is_named
    real_java
    ranged = lambda do |values|
      desk(cfg: { TRIED => "  TopUp_rides <- TopUp_rides_tried" }, tla: { "\nInit ==" => "\nTopUp_rides_tried == #{values}\n\nInit ==" }).cfg
    end
    cfg = ranged.call("0..5")

    assert_match(/^  Passes_TopUp_rides = \{0, 1, 2\}$/, cfg)
    assert_match(/^\\\*   Passes_TopUp_rides: 3 to 5\n\\\* A call of theirs that needs one of these never runs here, so TLC says nothing about it, also when it finds no error\.$/, cfg)
    assert_match(/^\\\*   Passes_TopUp_rides: 3, 50000$/, ranged.call("0..3 \\cup {50000}"))
    refute_match(/Passes_TopUp_rides:|never runs/, ranged.call("0..2"))
    assert_no_answer(%r{spec/Passes\.tla:\d+: Pinky can't use this in another spec yet: values that aren't written out}) { ranged.call("(0..5) \\ {3}") }
  end

  def test_a_set_on_two_lines_is_read_whole
    real_java

    assert_match(/^  Passes_TopUp_rides = \{0, 1, 2\}$/, desk(cfg: { TRIED => "  TopUp_rides = {0, 1,\n    2}" }).cfg)
  end
end
