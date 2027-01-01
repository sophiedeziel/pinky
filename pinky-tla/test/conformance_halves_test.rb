# frozen_string_literal: true

require "fileutils"
require "minitest/autorun"
require "pinky/internal/tla/conformance/parts"
require "pinky/internal/tla/conformance/declared"
require "pinky/internal/tla/conformance/promises"
require_relative "support/half"

# Conformance compares a spec with half of another module's flow, once Connection has compared the half with what the export writes for it.
# What the parts that aren't there answer or refuse is left open, so the half never reads done (RFC 0016, "Flows").
class ConformanceHalvesTest < Minitest::Test
  include Half

  Conformance = Pinky::Internal::TLA::Conformance
  SAME = "each part here gets what the code gives it"
  LEFT_OPEN = "only half of it is here, so it stays open, also when each part here is done: what Mall::EndVisit answers or refuses is left open, and a part here can look broken where the whole flow would refuse first"
  # Nothing in the code refuses the code 2 any more, so Leave breaks the rule.
  NOTHING_REFUSES = { **MARKED, "input.code <= 1 }" => "input.code <= 2 }" }.freeze
  # A till may have the code 2, so MarkTill does what its part says.
  ANY_CODE = { **MARKED, "till.code <= 1 }" => "till.code <= 2 }" }.freeze

  def reader = TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java)))
  def modules = @apps.map { |name| Object.const_get(name) }

  # The rows of Parts for Desk.tla alone, with no other spec beside it, by name.
  def parts(changes, edits = {})
    exports("Desk::Till", changes:, edits:)
    rows(reader.read(path("spec/Desk.tla")))
  end

  def rows(spec, **) = Pinky::Internal::Prover::Solver.open { |solver| Conformance::Parts.of(spec, modules, folder: path("spec"), solver:, reader:, **) }.to_h { |row| [row.name, row] }

  # The rule looks broken in Desk alone, where nothing refuses the code 2 that Leave gives MarkTill. In the code, ending the visit refuses it
  # first. Desk can't tell that app from one that is really broken, so neither reads done.
  def test_a_correct_app_and_a_broken_one_read_the_same_in_half_of_a_flow
    real_java
    correct, broken = [MARKED, NOTHING_REFUSES].map { |changes| parts(changes) }

    [correct, broken].each do |rows|
      half = rows.fetch("Mall_Leave")

      assert_equal :open, half.status
      assert_equal [SAME, LEFT_OPEN, "its part MarkTill is open"], half.reasons
      assert_equal :open, rows.fetch("MarkTill").status
      assert_match(/broke the rule "a till is never spoilt"/, rows.fetch("MarkTill").reasons.join)
    end
    assert_equal correct.transform_values(&:to_h), broken.transform_values(&:to_h)
  end

  # What a part of the half says is compared with its operation: Connection leaves that to conformance.
  def test_a_mistake_in_a_part_of_a_half_is_found
    real_java
    right = parts(ANY_CODE)

    assert_equal :done, right.fetch("MarkTill").status
    assert_equal :open, right.fetch("Mall_Leave").status, "a half is never searched, also when each part here is done"
    assert_equal [SAME, LEFT_OPEN, "its part MarkTill is done"], right.fetch("Mall_Leave").reasons

    wrong = parts(ANY_CODE, { "Desk.tla" => { "MarkTill_allowed(before, till_id, code) ==\n  /\\ not_found:: till_id \\in DOMAIN before\n  /\\ closed:: before[till_id].status \\in {\"open\"}" =>
                                                "MarkTill_allowed(before, till_id, code) ==\n  /\\ not_found:: till_id \\in DOMAIN before" } })

    assert_equal :open, wrong.fetch("MarkTill").status
    assert_equal [SAME, LEFT_OPEN, "its part MarkTill is open"], wrong.fetch("Mall_Leave").reasons
  end

  # #459: another module's flow whose every part is here. Nothing is left open, so it reads as a flow of this module does.
  def test_a_half_with_no_part_away_reads_as_a_whole_flow
    real_java
    rows = parts(ANY_CODE.merge("    part EndVisit\n    part Desk::MarkTill\n" => "    part Desk::MarkTill\n"))

    assert_equal [:searched, []], [rows.fetch("Mall_Leave").status, rows.fetch("Mall_Leave").reasons]
    assert_equal [SAME.sub(" here", ""), "its part MarkTill is done", "a flow reads searched, as RFC 0016 says, also when each part is done"], rows.fetch("Mall_Leave").notes
  end

  # A half that says something else than the export is refused, as Connection refuses it, and so is any half without a reader to compare it.
  def test_a_half_that_is_not_compared_is_refused
    real_java
    exports("Desk::Till", changes: ANY_CODE, edits: { "Desk.tla" => { "/\\ MarkTill_allowed(till, till_id, code)" => "/\\ MarkTill_allowed(till, till_id, 0)" } })
    spec = reader.read(path("spec/Desk.tla"))

    assert_no_answer(/Mall!Leave says something else here than the code/) { rows(spec) }
    FileUtils.rm_rf(path("spec"))
    exports("Desk::Till", changes: ANY_CODE)
    spec = reader.read(path("spec/Desk.tla"))
    [
      -> { Pinky::Internal::Prover::Solver.open { |solver| Conformance::Parts.of(spec, modules, folder: path("spec"), solver:) } },
      -> { Pinky::Internal::Prover::Solver.open { |solver| Conformance::Promises.of(spec, modules, folder: path("spec"), solver:) } },
      -> { Pinky::Internal::Prover::Solver.open { |solver| Conformance::Calls.of(spec, modules, folder: path("spec"), solver:) } },
      -> { Conformance::Declared.of(spec, modules, folder: path("spec")) }
    ].each { |compare| assert_no_answer(/Mall!Leave has nothing to compare it with here/) { compare.call } }
  end

  # Every export of these apps alone, given back to conformance: no half is refused, and none is done.
  def test_no_half_of_an_export_is_refused
    real_java
    halves = { MARKED => [], RICH => [], {} => [] }
    halves.each do |changes, found|
      TLA::Connection.aggregates(app(APP, changes)).each do |kind|
        FileUtils.rm_rf(path("spec"))
        export = TLA::Export.of(kind, modules, folder: @folder, specs: ["spec"])
        write("spec/#{export.name}.tla", export.tla)
        write("spec/#{export.name}.cfg", export.cfg)
        spec = reader.read(path("spec/#{export.name}.tla"))
        connection = TLA::Connection.new(spec, modules, reader:)

        assert_empty connection.problems(path("spec"))
        named = connection.halves.map { |one| "#{one.home}_#{one.name}" }
        all = rows(spec)
        named.each { |name| assert_equal :open, all.fetch(name).status, name }
        Pinky::Internal::Prover::Solver.open { |solver| [Conformance::Promises, Conformance::Calls].each { |one| one.of(spec, modules, folder: path("spec"), solver:, reader:) } }
        Conformance::Declared.of(spec, modules, folder: path("spec"), reader:)
        found.concat(named.map { |name| "#{kind.name}: #{name}" })
      end
    end

    assert_equal [["Passes::Pass: Desk_Ride", "Passes::Pass: Desk_Sell", "Desk::Till: Mall_Leave"],
                  ["Passes::Pass: Desk_Ride", "Passes::Pass: Desk_Sell", "Passes::Holder: Desk_Ride", "Passes::Holder: Desk_Sell"],
                  ["Passes::Pass: Desk_Ride", "Passes::Pass: Desk_Sell"]], halves.values
  end

  # A spec that uses another one is still refused, half or not: what Desk reads of Passes isn't compared with the code yet.
  def test_a_spec_that_uses_another_is_still_refused
    real_java
    desk(ANY_CODE)

    assert_no_answer(/it uses Passes, and Pinky can't compare a spec that uses another module's with the code yet/) { rows(reader.read(path("spec/Desk.tla"))) }
  end
end
