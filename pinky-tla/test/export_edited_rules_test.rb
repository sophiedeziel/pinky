# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/edited"

# What the rules of the other spec say once a person changed them, and what of its .cfg is not checked here.
class ExportEditedRulesTest < Minitest::Test
  include Edited

  # A new pass has one ride, so each rule here is broken at once.
  def test_what_a_person_adds_to_fields_is_a_rule_too
    real_java
    fields = "Fields == \\A pass_id \\in DOMAIN pass : pass[pass_id] \\in Pass"
    none = "\\A pass_id \\in DOMAIN pass : pass[pass_id].rides = 0"
    carried = "Passes_Fields == Passes!Fields"

    refute_includes desk.tla, carried
    { "one more condition" => "Fields ==\n  /\\ \\A pass_id \\in DOMAIN pass : pass[pass_id] \\in Pass\n  /\\ #{none}",
      "a condition on the same line" => "#{fields} /\\ pass[pass_id].rides = 0",
      "another set" => "Few == [rides: {0}]\n\nFields == \\A pass_id \\in DOMAIN pass : pass[pass_id] \\in Few" }.each do |name, edited|
      export = desk(tla: { fields => edited })

      assert_includes export.tla, carried, name
      assert_match(/^  Passes_Fields$/, export.cfg, name)
      assert_equal :invariant, check(export, steps: 3), name
    end
    twin = desk(tla: { fields => "#{fields}\n\nNone == #{none}" }, cfg: { RULES => "#{RULES}  None\n" })

    assert_equal :invariant, check(twin, steps: 3)
    # Mall uses Desk, whose Fields names the set of Passes. One that a person wrote in Desk is Desk's own.
    mall = ->(edits) { exports("Passes::Pass", "Desk::Till", "Mall::Visit", edits:).tla }

    refute_match(/^\w+_Fields/, mall.call({}))
    assert_match(/^Desk_Fields == Desk!Fields$/, mall.call({ "Desk.tla" => { "passes_pass[pass_id] \\in Passes!Pass" => "passes_pass[pass_id] \\in Passes_Pass", "\nFields ==" => "\nPasses_Pass == [rides: {0}]\n\nFields ==" } }))
    assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: it names Fields, which spec/Passes\.tla doesn't define}) { desk(tla: { fields => "" }) }
    # Desk has no holders, so it can't check a Fields that says more of them. As it was written, it says nothing that is missed.
    rich = ->(edits) { exports("Passes::Holder", "Desk::Till", changes: RICH, edits:).then { |export| notes(export) } }

    refute_includes rich.call({}).join, "Fields"
    assert_includes rich.call({ "Passes.tla" => { /^  \/\\ \\A holder_id \\in DOMAIN holder : holder\[holder_id\] \\in Holder$/ => "  /\\ \\A holder_id \\in DOMAIN holder : holder[holder_id] \\in Holder\n  /\\ DOMAIN holder = {}" } }), "spec/Passes.cfg has INVARIANT Fields, which isn't checked here."
  end

  def test_what_only_the_other_cfg_has_checked_is_named
    real_java
    up = { "\n====" => "\nUp == [][\\A id \\in DOMAIN pass : pass'[id].rides >= pass[id].rides - 1]_pass\n\n====" }
    export = desk(tla: up, cfg: { RULES => "#{RULES}PROPERTY Up\n" })

    assert_equal ["spec/Passes.cfg has PROPERTY Up, which isn't checked here."], notes(export)
    assert_includes export.tla, "\\* spec/Passes.cfg has PROPERTY Up, which isn't checked here."
    assert_empty notes(desk)
    # TLC checks no ASSUME of a spec that is used, and each spec has a constraint of its own.
    assumed = desk(tla: { "VARIABLES pass\n" => "ASSUME 1 = 2\nASSUME PassIds = {}\nVARIABLES pass\n" })
    lines = File.readlines(path("spec/Passes.tla")).each_with_index.filter_map { |line, at| at + 1 if line.match?(/ 1 = 2| PassIds = /) }

    assert_equal lines.map { |line| "spec/Passes.tla:#{line} has an ASSUME of its own, which isn't checked here." }, notes(assumed)
    assert_equal ["spec/Passes.cfg has CONSTRAINT Within_steps with more than a number of steps, which isn't checked here."],
                 notes(desk(tla: { "TLCGet(\"level\") <= 5" => "TLCGet(\"level\") <= 5 /\\ pass = <<>>" }))
    assert_empty notes(desk(tla: { "TLCGet(\"level\") <= 5" => "TLCGet(\"level\") <= 7" }))
    # Desk has no holders, so it can't check their rule.
    rich = exports("Passes::Holder", "Desk::Till", changes: RICH)

    assert_equal ["spec/Passes.cfg has INVARIANT Holder_1, which isn't checked here."], notes(rich)
    refute_match(/Holder_1$/, rich.cfg)
  end
end
