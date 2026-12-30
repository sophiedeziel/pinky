# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/other_spec"

# The rules and the postconditions in the .tla of another spec.
class ExportOtherSpecRulesTest < Minitest::Test
  include OtherSpec

  ROWS = {
    "a rule that a .cfg lists" => Row.new(tla: { RULED => "\nR == #{ANY} < 9\n#{RULED}" }, more: "INVARIANT R\n", says: :used, rule: "Passes_R"),
    "a rule that no .cfg lists" => Row.new(tla: { RULED => "\nR == #{ANY} = 0\n#{RULED}" }, says: /#{format(UNLISTED.source, 'R \(spec\/Passes\.tla:\d+\)')}/),
    "a postcondition" => Row.new(tla: { RULED => "\nTopUp_ensures(before, after, pass_id, rides) == FALSE\n#{RULED}" }, says: %r{\APostconditions that aren't checked here, and that pnk spec will check \(#180\): TopUp_ensures \(spec/Passes\.tla:\d+\)\.\z}),
    # UseRide has a UseRide_allowed too, and what a flow may take from it isn't named.
    "a postcondition of a flow's part" => Row.new(tla: { RULED => "\nUseRide_ensures(before, after, pass_id) == FALSE\n#{RULED}" }, says: %r{\APostconditions that aren't checked here, and that pnk spec will check \(#180\): UseRide_ensures \(spec/Passes\.tla:\d+\)\.\z}),
    "a postcondition of no call" => Row.new(tla: { RULED => "\nGhost_ensures(before, after) == FALSE\n#{RULED}" }, says: /#{format(UNLISTED.source, 'Ghost_ensures \(spec\/Passes\.tla:\d+\)')}/),
    # Each of these names is that of a definition, and of no call (tickoff, on #379).
    **%w[Fields Init Money].to_h do |name|
      ["a rule called #{name}_ensures", Row.new(tla: { RULED => "\nMoney == #{ANY} < 9\n\n#{name}_ensures(before, after) == FALSE\n#{RULED}" }, says: /#{format(UNLISTED.source, "Money \\(\\S+\\), #{name}_ensures \\(spec\\/Passes\\.tla:\\d+\\)")}/)]
    end,
    "a rule about a state, called as a postcondition" => Row.new(tla: { RULED => "\nTopUp_ensures == #{ANY} = 0\n#{RULED}" }, says: /#{format(UNLISTED.source, 'TopUp_ensures \(spec\/Passes\.tla:\d+\)')}/),
    "a postcondition of a name that is only _allowed" => Row.new(tla: { RULED => "\nMoney_allowed(before) == TRUE\n\nMoney_ensures(before, after) == FALSE\n#{RULED}" }, says: /#{format(UNLISTED.source, 'Money_ensures \(spec\/Passes\.tla:\d+\)')}/),
    "a requirement called as a postcondition" => Row.new(tla: { DECLARED => "#{DECLARED}#{USED}" }, files: requirements("TopUp_ensures(before, after) == FALSE"), says: /#{format(UNLISTED.source, 'TopUp_ensures \(spec\/PassesRequirements\.tla:\d+\)')}/)
  }.freeze

  def test_every_kind_of_thing_is_used_or_named_or_refused = assert_rows(ROWS)

end
