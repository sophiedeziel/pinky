# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "pinky/internal/tla/conformance/calls"
require "pinky/internal/tla/conformance/parts"
require "pinky/internal/tla/conformance/declared"
require "pinky/internal/tla/conformance/promises"
require_relative "support/connected"

# Conformance compares a spec that uses another module's spec. Desk has the passes of Passes and no holders: Passes is given them as empty, and
# TLC would take that for an empty system, in which every rule about holders holds. So nothing about holders is checked in Desk, and the
# report says so (RFC 0016, "Flows").
class ConformanceOtherSpecsTest < Minitest::Test
  include Connected

  Conformance = Pinky::Internal::TLA::Conformance
  # A holder counts one, and making one gives it a count of 1.
  COUNTED = {
    **RICH,
    "    evolve { creates(Welcomed) { |_event| new } }" =>
      "    field :count, Integer, min: 0, max: 2\n    invariant(\"a holder counts one\", refusal: :counted, next: \"Stop.\") { |holder| holder.count <= 1 }\n" \
      "    evolve { creates(Welcomed) { |_event| new(count: 1) } }"
  }.freeze
  # The mistake: making a holder breaks that rule.
  MISCOUNTED = { **COUNTED, COUNTED.keys.last => COUNTED.values.last.sub("new(count: 1)", "new(count: 2)") }.freeze
  EMPTY = "it reads Passes!holder, which Desk.tla gives as empty, so Desk.tla doesn't check it"

  def reader = TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java)))
  def modules = @apps.map { |name| Object.const_get(name) }

  # The spec of `home`, next to Passes.tla, which has holders.
  def spec(changes, home, edits = {})
    FileUtils.rm_rf(path("spec"))
    exports("Passes::Holder", "Desk::Till", changes:, edits:)
    reader.read(path("spec/#{home}.tla"))
  end

  # The rows of each comparison, as plain data.
  def compared(spec)
    given = { folder: path("spec"), reader: }
    rows = Pinky::Internal::Prover::Solver.open { |solver| [Conformance::Calls, Conformance::Parts, Conformance::Promises].flat_map { |one| one.of(spec, modules, solver:, **given) } }
    declared = Conformance::Declared.of(spec, modules, **given)
    { rows: rows.map(&:to_h), declared: declared.rows.map(&:to_h), agrees: declared.compared.map(&:to_h), left: declared.uncompared.map(&:to_h) }
  end

  # Desk can't tell the app that breaks the rule about holders from the one that keeps it, so nothing about holders reads done there. Passes,
  # which has the holders, finds the mistake.
  def test_a_mistake_in_records_given_as_empty_is_never_hidden_by_a_row_that_is_done
    real_java
    right, wrong = [COUNTED, MISCOUNTED].map { |changes| compared(spec(changes, "Desk")) }

    assert_equal right, wrong
    assert_empty right[:rows].select { |row| row[:status] == :done && (row[:unit] == "Passes" || row[:name].to_s.include?("Holder")) }
    left = right[:left].select { |one| one[:reason] == EMPTY }.map { |one| one[:name] }

    assert_equal %w[Passes!Fields Passes!Holder_1 Passes!Holder_2 Passes!Welcome], left.sort, "each rule and action of Passes that reads holders"
    assert_includes right[:left].map { |one| one.values_at(:name, :reason) }, ["Passes_Pass", "Passes.tla says what these records hold, so Pinky compares them in that spec"]

    made = ->(changes) { Pinky::Internal::Prover::Solver.open { |solver| Conformance::Parts.of(spec(changes, "Passes"), modules, folder: path("spec"), solver:, reader:) }.find { |row| row.name == "MakeHolder" } }
    assert_equal :done, made.call(COUNTED).status
    assert_match(/broke the rule "a holder counts one"/, made.call(MISCOUNTED).reasons.join, "the mistake is there, where the holders are")
  end

  # A flow of Desk asks the parts that Passes has for its passes, in the code's order: that is compared, and Passes compares the parts.
  def test_a_flow_with_the_parts_of_another_spec_is_compared
    real_java
    found = compared(spec(COUNTED, "Desk"))

    assert_equal %w[Ride Sell], found[:agrees].select { |one| one[:what] == :parts }.map { |one| one[:name] }.sort
    assert_equal %w[Ride Sell], found[:declared].select { |one| one[:group] == :action }.map { |one| one[:name] }.sort
    found[:declared].each { |one| assert_match(/\Aits parts are the same, in the same order\. Pinky can't compare a whole flow yet/, one[:reason], one[:name]) }
    refute(found[:rows].any? { |row| row[:unit] == "Passes" }, "Passes compares its own rules")
  end

  # A rule of Desk itself about holders would hold here for any app: it is refused, by name.
  def test_a_rule_here_about_records_given_as_empty_is_refused
    real_java
    rule = { "Desk.tla" => { "\nPasses_Pass_2 == Passes!Pass_2\n" => "\nPasses_Pass_2 == Passes!Pass_2\n\nHolders == Passes!Holder_2\n" } }
    compared(spec(MISCOUNTED, "Desk")) # The correct twin.
    with = spec(MISCOUNTED, "Desk", rule)
    given = { folder: path("spec"), reader: }
    [
      -> { Pinky::Internal::Prover::Solver.open { |solver| Conformance::Promises.of(with, modules, solver:, **given) } },
      -> { Pinky::Internal::Prover::Solver.open { |solver| Conformance::Parts.of(with, modules, solver:, **given) } },
      -> { Pinky::Internal::Prover::Solver.open { |solver| Conformance::Calls.of(with, modules, solver:, **given) } },
      -> { Conformance::Declared.of(with, modules, **given) }
    ].each { |compare| assert_no_answer(/Holders reads Passes!holder, which this spec doesn't have, so it can't check it/) { compare.call } }
  end
end
