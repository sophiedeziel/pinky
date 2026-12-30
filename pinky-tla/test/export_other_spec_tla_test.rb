# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/other_spec"

# What the .tla of another spec has: what the export wrote, changed by a person, and the constants, variables and modules of its own.
class ExportOtherSpecTlaTest < Minitest::Test
  include OtherSpec

  ROWS = {
    "as it was exported" => Row.new(says: :used),
    "a part that does something else" => Row.new(tla: { "before[pass_id].rides - 1]" => "before[pass_id].rides - 2]" }, says: :used),
    "a part in another form" => Row.new(tla: { "UseRide_allowed(before, pass_id) ==" => "UseRide_allowed(before, id) ==", "DOMAIN before\n  \\* the pass" => "DOMAIN before\n  \\* a pass", "before[pass_id].rides > 0" => "TRUE", "not_found:: pass_id \\in DOMAIN before\n  \\* a" => "not_found:: id \\in DOMAIN before\n  \\* a" },
                                        says: [/Passes\.tla:\d+: UseRide_allowed takes before, id/]),
    "an own action" => Row.new(tla: { "pass[pass_id].rides + rides]" => "pass[pass_id].rides + rides + 1]" }, says: :used),
    "an own action with a condition around it" => Row.new(tla: { " : TopUp(pass_id, rides)" => " : TopUp(pass_id, rides) /\\ rides > 1" }, says: [/Passes\.tla:\d+: .*more than one action/]),
    "Init" => Row.new(tla: { "  /\\ pass = <<>>" => "  /\\ pass = <<>>\n  /\\ FALSE" }, says: [/Init says something else/]),
    "Next" => Row.new(tla: { "Next == Operations \\/ Environment" => "Next == Operations" }, says: [/Passes\.tla:\d+: Next has to be/]),
    "Fields, with more in it" => Row.new(tla: { "Fields == #{ANY.delete_suffix(".rides")} \\in Pass" => "Fields == #{ANY.delete_suffix(".rides")} \\in Pass /\\ TRUE" }, says: :used, rule: "Passes_Fields"),
    "Within_steps, with more in it" => Row.new(tla: { "TLCGet(\"level\") <= 5" => "TLCGet(\"level\") <= 5 /\\ TRUE" }, says: "spec/Passes.cfg has CONSTRAINT Within_steps with more than a number of steps, which isn't checked here."),
    "an ASSUME" => Row.new(tla: { DECLARED => "ASSUME 1 = 2\n#{DECLARED}" }, says: %r{\Aspec/Passes\.tla:\d+ has an ASSUME of its own, which isn't checked here\.\z}),
    "a constant that nothing uses" => Row.new(tla: { "  TopUp_rides\n" => "  TopUp_rides,\n  Most\n" }, more: "CONSTANT Most = 1\n", says: %r{\Aspec/Passes\.tla:\d+ has a constant Most that nothing uses\.\z}),
    "a constant that a rule uses" => Row.new(tla: { "  TopUp_rides\n" => "  TopUp_rides,\n  Most\n", RULED => "\nR == #{ANY} < Most\n#{RULED}" }, more: "INVARIANT R\nCONSTANT Most = 1\n", says: [%r{spec/Passes\.cfg:\d+: .*no value for Most}]),
    "a variable that a call changes" => Row.new(tla: { DECLARED => "VARIABLES pass, clock\n", "  /\\ pass = <<>>" => "  /\\ pass = <<>>\n  /\\ clock = 0", "rides + rides]" => "rides + rides]\n  /\\ clock' = 1" }, says: [/TopUp needs Passes!clock/]),
    "a THEOREM" => Row.new(tla: { RULED => "\nTHEOREM 1 = 1\n#{RULED}" }, says: [/Passes\.tla:\d+: THEOREM/]),
    "an AXIOM" => Row.new(tla: { DECLARED => "AXIOM 1 = 1\n#{DECLARED}" }, says: [/Passes\.tla:\d+: AXIOM/]),
    "a LOCAL definition" => Row.new(tla: { RULED => "\nLOCAL R == 1\n#{RULED}" }, says: [/Passes\.tla:\d+: LOCAL/]),
    "a module inside it" => Row.new(tla: { RULED => "\n---- MODULE Inner ----\nX == 1\n====\n#{RULED}" }, says: [/a module inside another one/]),
    "an INSTANCE under another name" => Row.new(tla: { DECLARED => "#{DECLARED}H == INSTANCE Helper\n" }, files: helper("Zero == 0"), says: [/Helper is used under the name H/])
  }.freeze

  def test_every_kind_of_thing_is_used_or_named_or_refused = assert_rows(ROWS)

end
