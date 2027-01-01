# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/parts"
require "pinky/internal/tla/conformance/declared"
require "pinky/internal/tla/conformance/promises"
require_relative "support/exported"

# #181, the round trip: Pinky's own example app, compared with its own export. What is left open is what RFC 0016 leaves open: the
# postcondition of a flow (#182), and half of another module's flow. The spec is recorded, so no test starts Java. After a change to the
# app or the export: RECORD=1.
class ConformanceRoundTripTest < Minitest::Test
  include Exported

  Conformance = TLA::Conformance
  FERRY = File.expand_path("../../pinky-cli/test/support/ferry", __dir__)
  require "#{FERRY}/app.rb"
  FLOW_ENSURES = ["Pinky can't compare the postcondition of a flow yet (#182)"].freeze

  def modules = Pinky::Internal::Layout.modules

  # Each row of every comparison, as its status and reasons, by the part of conformance and the name. `edits` are planted in the export.
  def rows(edits = {})
    java = real_java
    reader = TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: tools(java)))
    [[Crossings, :Sailing], [Passes, :Pass]].each do |home, name|
      export = TLA::Export.of(home.const_get(name), modules, folder: @folder, specs: ["spec"])
      tla = edits.fetch(export.name, {}).reduce(export.tla) { |text, (right, wrong)| text.sub(right) { wrong }.tap { |changed| refute_equal text, changed, right } }
      write("spec/#{export.name}.tla", tla)
      write("spec/#{export.name}.cfg", export.cfg)
    end
    %w[Crossings Passes].to_h do |name|
      spec = reader.read(path("spec/#{name}.tla"))
      declared = Conformance::Declared.of(spec, modules, folder: path("spec"), reader:).rows.map { |row| ["Declared #{row.name}", [row.status, [row.reason]]] }
      compared = Pinky::Internal::Prover::Solver.open do |solver|
        [Conformance::Calls, Conformance::Parts, Conformance::Promises].flat_map do |one|
          one.of(spec, modules, folder: path("spec"), solver:, reader:).map { |row| ["#{one.name.split("::").last} #{row.name}", [row.status, row.reasons]] }
        end
      end
      [name, (declared + compared).to_h]
    end
  end

  def test_the_example_app_conforms_to_its_own_export
    found = rows
    done = [:done, []]
    searched = [:searched, []]
    flow = [:open, FLOW_ENSURES]

    assert_equal({ "Calls Depart" => done, "Calls Schedule" => done, "Parts Board" => done, "Parts Schedule" => done, "Parts Passes_UseRides" => done,
                   "Parts BoardWithPass" => searched, "Parts OpenWithPass" => searched, "Promises Sailing_1" => done, "Promises Passes_Pass_1" => done,
                   "Promises Board_ensures" => done, "Promises Schedule_ensures" => done, "Promises BoardWithPass_ensures" => flow, "Promises OpenWithPass_ensures" => flow },
                 found.fetch("Crossings"))
    passes = found.fetch("Passes")
    assert_equal({ "Calls Issue" => done, "Parts UseRides" => done, "Promises Pass_1" => done }, passes.reject { |name, _| name.start_with?("Parts Crossings_") })
    %w[Crossings_BoardWithPass Crossings_OpenWithPass].each do |half|
      status, reasons = passes.fetch("Parts #{half}")
      assert_equal :open, status, half
      assert reasons.any? { |reason| reason.start_with?("only half of it is here") }, reasons.inspect
    end
  end

  # The twin: one mistake planted in the export for each part of conformance, and only its own rows open.
  def test_a_mistake_in_the_export_is_found
    crossings = rows("Crossings" => {
                       "/\\ full:: before[sailing_id].capacity - before[sailing_id].aboard >= passengers" => "/\\ full:: before[sailing_id].capacity - before[sailing_id].aboard > passengers",
                       "/\\ not_boarding:: sailing[sailing_id].status \\in {\"boarding\"}\n  /\\ sailing' = [sailing EXCEPT ![sailing_id].status = \"departed\"]" =>
                         "/\\ sailing' = [sailing EXCEPT ![sailing_id].status = \"departed\"]",
                       "/\\ after[sailing_id].aboard = 0" => "/\\ after[sailing_id].aboard = 1"
                     }).fetch("Crossings")
    open = crossings.select { |_, (status, _)| status == :open }

    assert_equal ["Calls Depart", "Parts Board", "Parts BoardWithPass", "Parts OpenWithPass", "Promises BoardWithPass_ensures", "Promises OpenWithPass_ensures", "Promises Schedule_ensures"], open.keys.sort
    assert_match(/\Athe code accepts, and the spec refuses with :full, /, open.fetch("Parts Board").last.first)
    assert_match(/\Athe code refuses with :not_boarding, and the spec allows it, /, open.fetch("Calls Depart").last.first)
    assert_match(/\Aan accepted call of Crossings::Schedule breaks it, /, open.fetch("Promises Schedule_ensures").last.first)
    assert_includes open.fetch("Parts BoardWithPass").last, "its part Board is open"
  end
end
