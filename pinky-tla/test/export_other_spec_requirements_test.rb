# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/other_spec"

# The requirements beside another spec, and a file that it EXTENDS.
class ExportOtherSpecRequirementsTest < Minitest::Test
  include OtherSpec

  TWO = "R == (DOMAIN holder # {}) => (DOMAIN pass # {})"
  ROWS = {
    "a requirement" => Row.new(tla: { DECLARED => "#{DECLARED}#{USED}R == Req!R\n" }, more: "INVARIANT R\n", files: requirements("R == #{ANY} < 9"), says: :used, rule: "Passes_R"),
    "a requirement, used without a name" => Row.new(tla: { DECLARED => "#{DECLARED}INSTANCE PassesRequirements\n" }, more: "INVARIANT R\n", files: requirements("R == #{ANY} < 9"), says: :used, rule: "Passes_R"),
    "a requirement about two records" => Row.new(changes: :rich, tla: { "\nPassIds_given ==" => "\n#{USED}R == Req!R\n\nPassIds_given ==" }, more: "INVARIANT R\n", files: requirements(TWO, "holder, pass"), says: "spec/Passes.cfg has INVARIANT R, which isn't checked here."),
    "a requirement about two records, used without a name" => Row.new(changes: :rich, tla: { "\nPassIds_given ==" => "\nINSTANCE PassesRequirements\n\nPassIds_given ==" }, more: "INVARIANT R\n", files: requirements(TWO, "holder, pass"), says: "spec/Passes.cfg has INVARIANT R, which isn't checked here."),
    "a requirement that no .cfg lists" => Row.new(tla: { DECLARED => "#{DECLARED}#{USED}" }, files: requirements("R == #{ANY} = 0"), says: /#{format(UNLISTED.source, 'R \(spec\/PassesRequirements\.tla:\d+\)')}/),
    "requirements that it doesn't use" => Row.new(files: requirements("R == #{ANY} = 0"), says: "spec/Passes.tla doesn't use PassesRequirements.tla, which is beside it, so nothing checks the rules there."),
    "an ASSUME in the requirements" => Row.new(tla: { DECLARED => "#{DECLARED}#{USED}R == Req!R\n" }, more: "INVARIANT R\n", files: requirements("ASSUME 1 = 2\nR == #{ANY} < 9"), says: "spec/PassesRequirements.tla:4 has an ASSUME of its own, which isn't checked here."),
    "a rule of a file that it EXTENDS" => Row.new(tla: { EXTENDED => "EXTENDS Integers, TLC, Helper\n" }, more: "INVARIANT R\n", files: helper("R == 1 = 1"), says: :used, rule: "Passes_R"),
    "an ASSUME in a file that it EXTENDS" => Row.new(tla: { EXTENDED => "EXTENDS Integers, TLC, Helper\n", "rides >= 0\n====" => "rides >= Least\n====" }, files: helper("ASSUME 1 = 2\nLeast == 0"), says: "spec/Helper.tla:3 has an ASSUME of its own, which isn't checked here.")
  }.freeze

  def test_every_kind_of_thing_is_used_or_named_or_refused = assert_rows(ROWS)

  # Its requirements are about the same values, so a small number for a limit has to be above theirs too.
  def test_the_numbers_of_the_requirements_count
    real_java
    changes = { "    field :rides, Integer\n" => "    field :rides, Integer, min: 0, max: 9_007_199_254_740_991\n", "new(rides: 1)" => "new(rides: 70_000)" }
    row = Row.new(changes:, tla: { DECLARED => "#{DECLARED}#{USED}R == Req!R\n" }, more: "INVARIANT R\n", files: self.class.requirements("R == #{ANY} < 80000"), says: :used)
    export = desk(row)

    assert_operator export.cfg[/^  Limit_9007199254740991 = (\d+)$/, 1].to_i, :>, 80_000
    assert_nil check(export, steps: 3)
    broken = row.with(files: self.class.requirements("R == #{ANY} < 70000"))

    assert_equal :invariant, check(desk(broken), steps: 3)
  end
end
