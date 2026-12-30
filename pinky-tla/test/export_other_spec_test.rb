# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# Every kind of thing that the other spec's files can hold. The export of Desk uses it, names it as not checked, or refuses it with its place.
# A kind that isn't in this table and that Pinky doesn't know is refused.
class ExportOtherSpecTest < Minitest::Test
  include Connected

  DECLARED = "VARIABLES pass\n"
  RULED = "\nWithin_steps =="
  EXTENDED = "EXTENDS Integers, TLC\n"
  ANY = "\\A pass_id \\in DOMAIN pass : pass[pass_id].rides"
  USED = "Req == INSTANCE PassesRequirements\n"
  Row = Data.define(:tla, :cfg, :more, :files, :changes, :says, :rule) do
    def initialize(says:, tla: {}, cfg: {}, more: "", files: {}, changes: {}, rule: nil) = super
  end

  def self.requirements(body, variables = "pass") = { "PassesRequirements" => "---- MODULE PassesRequirements ----\nEXTENDS Integers\nVARIABLES #{variables}\n#{body}\n====\n" }
  def self.helper(body) = { "Helper" => "---- MODULE Helper ----\nEXTENDS Integers\n#{body}\n====\n" }

  TWO = "R == (DOMAIN holder # {}) => (DOMAIN pass # {})"
  UNLISTED = /Nothing uses these and no \.cfg lists them, so nothing checks what they say: %s\./
  # What it says is :used (with the rule that Desk's .cfg then lists, if any), a String or a Regexp that a note has, or [Regexp] for a refusal.
  ROWS = {
    # The .tla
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
    "a requirement called as a postcondition" => Row.new(tla: { DECLARED => "#{DECLARED}#{USED}" }, files: requirements("TopUp_ensures(before, after) == FALSE"), says: /#{format(UNLISTED.source, 'TopUp_ensures \(spec\/PassesRequirements\.tla:\d+\)')}/),
    "a constant that nothing uses" => Row.new(tla: { "  TopUp_rides\n" => "  TopUp_rides,\n  Most\n" }, more: "CONSTANT Most = 1\n", says: %r{\Aspec/Passes\.tla:\d+ has a constant Most that nothing uses\.\z}),
    "a constant that a rule uses" => Row.new(tla: { "  TopUp_rides\n" => "  TopUp_rides,\n  Most\n", RULED => "\nR == #{ANY} < Most\n#{RULED}" }, more: "INVARIANT R\nCONSTANT Most = 1\n", says: [%r{spec/Passes\.cfg:\d+: .*no value for Most}]),
    "a variable that a call changes" => Row.new(tla: { DECLARED => "VARIABLES pass, clock\n", "  /\\ pass = <<>>" => "  /\\ pass = <<>>\n  /\\ clock = 0", "rides + rides]" => "rides + rides]\n  /\\ clock' = 1" }, says: [/TopUp needs Passes!clock/]),
    "a THEOREM" => Row.new(tla: { RULED => "\nTHEOREM 1 = 1\n#{RULED}" }, says: [/Passes\.tla:\d+: THEOREM/]),
    "an AXIOM" => Row.new(tla: { DECLARED => "AXIOM 1 = 1\n#{DECLARED}" }, says: [/Passes\.tla:\d+: AXIOM/]),
    "a LOCAL definition" => Row.new(tla: { RULED => "\nLOCAL R == 1\n#{RULED}" }, says: [/Passes\.tla:\d+: LOCAL/]),
    "a module inside it" => Row.new(tla: { RULED => "\n---- MODULE Inner ----\nX == 1\n====\n#{RULED}" }, says: [/a module inside another one/]),
    "an INSTANCE under another name" => Row.new(tla: { DECLARED => "#{DECLARED}H == INSTANCE Helper\n" }, files: helper("Zero == 0"), says: [/Helper is used under the name H/]),
    # The .cfg
    "a word that TLC doesn't have" => Row.new(cfg: { "INIT Init\n" => "INVENTED Pass_1\nINIT Init\n" }, says: [%r{\Aspec/Passes\.cfg:\d+: Pinky can't read "INVENTED"}]),
    "a rule that isn't defined" => Row.new(more: "INVARIANT Ghost\n", says: [%r{\Aspec/Passes\.cfg:\d+: it names Ghost}]),
    "a PROPERTY" => Row.new(tla: { RULED => "\nP == [][TRUE]_pass\n#{RULED}" }, more: "PROPERTY P\n", says: "spec/Passes.cfg has PROPERTY P, which isn't checked here."),
    "a VIEW" => Row.new(tla: { RULED => "\nV == pass\n#{RULED}" }, more: "VIEW V\n", says: "spec/Passes.cfg has VIEW V, which isn't checked here."),
    "CHECK_DEADLOCK TRUE" => Row.new(cfg: { "CHECK_DEADLOCK FALSE" => "CHECK_DEADLOCK TRUE" }, says: "spec/Passes.cfg has CHECK_DEADLOCK TRUE, which isn't checked here."),
    "another definition in the place of one" => Row.new(more: "CONSTANT Pass_1 <- Fields\n", says: [%r{spec/Passes\.cfg:\d+: .*a value for Pass_1}]),
    "a value for one module" => Row.new(more: "CONSTANT TopUp_rides =[Passes] 3\n", says: [%r{spec/Passes\.cfg:\d+: .*a value for TopUp_rides}]),
    "values that aren't tried" => Row.new(says: :used),
    # The requirements, and a file that it EXTENDS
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

  def test_every_kind_of_thing_is_used_or_named_or_refused
    real_java
    ROWS.each do |name, row|
      if row.says.is_a?(Array)
        assert_no_answer(row.says.first) { desk(row) }
        next
      end
      export = desk(row)
      notes = export.notes.take_while { |note| !note.start_with?("What other modules do is here") }

      assert_equal ["spec/Passes.tla"], export.uses, name
      row.says == :used ? assert_empty(notes, name) : assert(notes.any? { |note| row.says === note }, "#{name}: #{notes}")
      refute_match(/Nothing uses these/, notes.join, name) unless row.says.is_a?(Regexp) && row.says.source.include?("Nothing uses these")
      refute_match(/Postconditions/, notes.join, name) unless row.says.is_a?(Regexp) && row.says.source.include?("Postconditions")
      notes.each { |note| assert_includes export.tla.gsub(/\n\\\*\s*/, " "), note.split.first(6).join(" "), name }
      assert_match(/^  #{row.rule}$/, export.cfg, name) if row.rule
    end
  end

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

  # TLC takes a number that is only for this module too.
  def test_a_small_number_for_one_module
    real_java
    changes = { "    field :rides, Integer\n" => "    field :rides, Integer, min: 0, max: 9_007_199_254_740_991\n", "pass.rides > 0 }" => "pass.rides >= 15_000 }" }
    limit = /^  Limit_9007199254740991 = \d+$/
    with = ->(small) { desk(Row.new(changes:, cfg: { limit => "  Limit_9007199254740991 =[Passes] #{small}" }, says: :used)) }

    assert_match(/^  Limit_9007199254740991 =\[Passes\] 77777$/, with.call(77_777).cfg)
    assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: 100 stands for Limit_9007199254740991, and it isn't on the same side}) { with.call(100) }
  end

  # Desk.cfg gives Passes a number too. A person made that one larger, so the spec that uses both has it.
  def test_a_small_number_that_a_spec_hands_on
    real_java
    changes = { "    field :rides, Integer\n" => "    field :rides, Integer, min: 0, max: 9_007_199_254_740_991\n" }
    mall = exports("Passes::Pass", "Desk::Till", "Mall::Visit", changes:, edits: { "Desk.cfg" => { /^  Limit_9007199254740991 =\[Passes\] \d+$/ => "  Limit_9007199254740991 =[Passes] 88888" } })

    assert_match(/^  Limit_9007199254740991 =\[Passes\] 88888$/, mall.cfg)
  end

  private

  def desk(row)
    FileUtils.rm_rf(path("spec"))
    changes = row.changes == :rich ? RICH : row.changes
    row.files.each { |name, text| write("spec/#{name}.tla", text) }
    cfg = row.more.empty? ? row.cfg : { **row.cfg, /\z/ => row.more }
    exports(row.changes == :rich ? "Passes::Holder" : "Passes::Pass", "Desk::Till", changes:, edits: { "Passes.tla" => row.tla, "Passes.cfg" => cfg })
  end
end
