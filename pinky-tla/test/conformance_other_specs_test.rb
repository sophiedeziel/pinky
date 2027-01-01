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
  # Ride checks the pass, and tops it up with what that answered.
  ANSWERED = {
    "exposes :top_up\n" => "",
    "exposes :sell_pass, :use_ride, :check_pass, to: :flows" => "exposes :sell_pass, :use_ride, :check_pass, :top_up, to: :flows",
    "    part CloseTill\n    part Passes::UseRide\n" => "    part CloseTill\n    part Passes::CheckPass\n    part Passes::TopUp, rides: :rides\n"
  }.freeze
  EMPTY = "it reads Passes!holder, which Desk.tla gives as empty, so Desk.tla doesn't check it"

  def reader = TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java)))
  def modules = @apps.map { |name| Object.const_get(name) }

  # The spec of `home`, next to Passes.tla, which has holders. `files` are written in spec/ first.
  def spec(changes, home, edits = {}, files: {})
    FileUtils.rm_rf(path("spec"))
    files.each { |name, text| write("spec/#{name}.tla", text) }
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
    assert_empty found[:declared].reject { |one| one[:reason].start_with?("its parts are the same, in the same order.") }
    refute(found[:rows].any? { |row| row[:unit] == "Passes" }, "Passes compares its own rules")
    sell = found[:rows].find { |row| row[:name] == "Sell" && !row.key?(:unit) }
    assert_equal ["each part gets what the code gives it", "its part Passes!SellPass is another spec's, which compares it", "its part OpenTill is done"], sell[:reasons],
                 "what SellPass_after leaves open, its name, is any value"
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

  # What the requirements and the postconditions of Passes say of holders isn't checked in Desk either, and Passes compares them itself.
  def test_the_requirements_and_postconditions_of_the_other_spec_are_named_too
    real_java
    files = { "PassesRequirements" => "---- MODULE PassesRequirements ----\nEXTENDS Integers\nVARIABLES holder, pass\n" \
                                      "Counted == \\A holder_id \\in DOMAIN holder : holder[holder_id].count <= 1\n====\n" }
    edits = { "Passes.tla" => { "VARIABLES holder, pass\n" => "VARIABLES holder, pass\nReq == INSTANCE PassesRequirements\n",
                                "\nOperations ==" => "\nTopUp_ensures(before, after, pass_id, rides, about_id) == after[pass_id].rides > before[pass_id].rides\n\nOperations ==" } }
    found = compared(spec(COUNTED, "Desk", edits, files:))

    assert_includes found[:left].map { |one| one.values_at(:name, :reason) }, ["PassesRequirements!Counted", EMPTY]
    refute(found[:left].any? { |one| one[:name] == "Passes!TopUp_ensures" }, "it reads no holder")
    assert_empty found[:rows].select { |row| %w[Passes PassesRequirements].include?(row[:unit]) }
  end

  # A flow here may call another spec's parts, and nothing else of it: there its names can stand for something else.
  def test_a_flow_that_asks_something_else_of_another_spec_is_refused
    real_java
    asks = { "Desk.tla" => { "  IN /\\ CloseTill_allowed(till, till_id)\n" => "  IN /\\ CloseTill_allowed(till, till_id)\n     /\\ Passes!Pass_1\n" } }

    assert_no_answer(/Pinky can't compare Ride with the code: it uses Pass_1 of Passes through INSTANCE/) { Conformance::Declared.of(spec(COUNTED, "Desk", asks), modules, folder: path("spec"), reader:) }
  end

  # What a part of another spec answers, such as Passes!CheckPass_rides, is part of it too.
  def test_a_flow_that_takes_an_answer_of_another_spec_is_compared
    real_java
    FileUtils.rm_rf(path("spec"))
    exports("Passes::Pass", "Desk::Till", changes: ANSWERED)
    declared = Conformance::Declared.of(reader.read(path("spec/Desk.tla")), modules, folder: path("spec"), reader:)

    assert_includes File.read(path("spec/Desk.tla")), "rides == Passes!CheckPass_rides(passes_pass, pass_id)"
    assert_includes declared.compared.map(&:to_h), { what: :parts, name: "Ride", line: 43 }
  end

  # Only the definitions that the export writes for a part are another spec's parts: its answer CheckPass_rides is, and a helper named like one,
  # CheckPass_count, isn't (#494). There the helper can say anything.
  def test_a_flow_that_calls_a_helper_of_another_spec_is_refused
    real_java
    helper = { "Passes.tla" => { "\nSellPass_allowed" => "\nCheckPass_count(before, pass_id) == before[pass_id].rides\n\nSellPass_allowed" } }
    calls = { **helper, "Desk.tla" => { "Passes!CheckPass_rides(passes_pass, pass_id)" => "Passes!CheckPass_count(passes_pass, pass_id)" } }
    declared = lambda do |edits|
      FileUtils.rm_rf(path("spec"))
      exports("Passes::Pass", "Desk::Till", changes: ANSWERED, edits:)
      Conformance::Declared.of(reader.read(path("spec/Desk.tla")), modules, folder: path("spec"), reader:)
    end

    assert_includes declared.call(helper).compared.map(&:to_h), { what: :parts, name: "Ride", line: 43 }, "the twin, with the real answer"
    assert_no_answer(/Pinky can't compare Ride with the code: it uses CheckPass_count of Passes through INSTANCE/) { declared.call(calls) }
  end

  # What another spec's part leaves open is any value of its set, SellPass_any_name, which the export writes for the field. A set of the same form
  # that the export doesn't write is a helper (#494).
  def test_a_flow_that_takes_a_set_of_another_spec_that_no_part_leaves_open_is_refused
    real_java
    total = { "Passes.tla" => { "\nSellPass_after" => "\nSellPass_any_total == Pass_name\n\nSellPass_after" } }
    takes = { **total, "Desk.tla" => { "\\E any_name \\in Passes!SellPass_any_name :" => "\\E any_name \\in Passes!SellPass_any_total :" } }

    assert_includes Conformance::Declared.of(spec(COUNTED, "Desk", total), modules, folder: path("spec"), reader:).compared.map { |one| one.to_h.values_at(:what, :name) },
                    [:parts, "Sell"], "the twin, with the set that the export writes"
    assert_no_answer(/Pinky can't compare Sell with the code: it uses SellPass_any_total of Passes through INSTANCE/) { Conformance::Declared.of(spec(COUNTED, "Desk", takes), modules, folder: path("spec"), reader:) }
  end

  # An answer of another spec's part that the prover can't follow is any value of the set that the export writes for it, UseRide_any_answer_note:
  # a part too (#494).
  def test_a_flow_that_takes_any_value_of_an_answer_of_another_spec_is_compared
    real_java
    changes = {
      "class RideUsed < Pinky::Event; end" => "class RideUsed < Pinky::Event; field :note, String; end",
      "def decide(_pass, _input) = [RideUsed.new]" => "answers :note\n    def decide(pass, _input) = [RideUsed.new(note: pass.rides.to_s)]",
      "class TillClosed < Pinky::Event; end" => "class TillClosed < Pinky::Event; field :note, String; end",
      "    changes Till\n    emits TillClosed\n    def decide(_till, _input) = [TillClosed.new]" =>
        "    changes Till\n    emits TillClosed\n    input { field :note, String }\n    def decide(_till, input) = [TillClosed.new(note: input.note)]",
      "  class Till < Pinky::Aggregate\n    evolve do\n      creates(TillOpened) { |_event| new }\n      on TillClosed\n" =>
        "  class Till < Pinky::Aggregate\n    field :note, String\n    evolve do\n      creates(TillOpened) { |_event| new(note: \"\") }\n      on(TillClosed) { |till, event| till.with(note: event.note) }\n",
      "    part CloseTill\n    part Passes::UseRide" => "    part Passes::UseRide\n    part CloseTill"
    }
    FileUtils.rm_rf(path("spec"))
    exports("Passes::Pass", "Desk::Till", changes:)
    declared = Conformance::Declared.of(reader.read(path("spec/Desk.tla")), modules, folder: path("spec"), reader:)

    assert_includes File.read(path("spec/Desk.tla")), "any_answer_note \\in Passes!UseRide_any_answer_note :"
    assert_includes declared.compared.map { |one| one.to_h.values_at(:what, :name) }, [:parts, "Ride"]
  end

  # The whole action of another spec's operation isn't one of its parts either (#494): the flow calls its parts, as the export writes it. Connection
  # refuses it first, by its name.
  def test_a_flow_that_calls_the_whole_action_of_another_spec_is_refused
    real_java
    action = { "Passes.tla" => { "\nTopUp_allowed" => "\nSellPass(pass_id) == SellPass_allowed(pass, pass_id) /\\ pass' = SellPass_after(pass, pass_id)\n\nTopUp_allowed" } }
    calls = { **action, "Desk.tla" => { "      passes_pass_1 == Passes!SellPass_after(passes_pass, pass_id)\n" => "",
                                        "     /\\ Passes!SellPass_allowed(passes_pass, pass_id)\n     /\\ till' = till_1\n     /\\ passes_pass' = passes_pass_1\n" =>
                                          "     /\\ Passes!SellPass(pass_id)\n     /\\ till' = till_1\n" } }
    declared = lambda do |edits|
      FileUtils.rm_rf(path("spec"))
      exports("Passes::Pass", "Desk::Till", changes: ANSWERED, edits:)
      Conformance::Declared.of(reader.read(path("spec/Desk.tla")), modules, folder: path("spec"), reader:)
    end

    assert_includes declared.call(action).compared.map(&:to_h).map { |one| one.values_at(:what, :name) }, [:parts, "Sell"], "the twin, with its parts"
    assert_no_answer(/Sell uses Passes!SellPass without its _allowed, given the same/) { declared.call(calls) }
  end

  # What a flow gives the parts of another spec is compared too, and that spec compares the parts themselves.
  def test_what_a_flow_gives_the_parts_of_another_spec_is_compared
    real_java
    parts = lambda do |edits|
      FileUtils.rm_rf(path("spec"))
      exports("Passes::Pass", "Desk::Till", changes: ANSWERED, edits:)
      Pinky::Internal::Prover::Solver.open { |solver| Conformance::Parts.of(reader.read(path("spec/Desk.tla")), modules, folder: path("spec"), solver:, reader:) }.find { |row| row.name == "Ride" }
    end
    right = parts.call({})

    assert_equal :open, right.status
    assert_equal ["each part gets what the code gives it", "its part Passes!CheckPass is another spec's, which compares it",
                  "its part Passes!TopUp is another spec's, which compares it", "its part CloseTill is done"], right.reasons
    wrong = parts.call({ "Desk.tla" => { "rides == Passes!CheckPass_rides(passes_pass, pass_id)" => "rides == 1" } })

    assert_equal :open, wrong.status
    assert_match(/\APasses!TopUp_allowed gets 1 for rides \(Desk\.tla:\d+\), and the code gives it what Passes!CheckPass answers as rides\z/, wrong.reasons.first)
  end
end
