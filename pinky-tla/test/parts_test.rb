# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/parts"
require_relative "support/exported"

# The parts of the flows of the app below, against support/specs/parts/Crossings.tla, its own export. Each case puts one definition in the
# place of the right one. The spec is recorded, so no test starts Java. After a change to it: RECORD=1.
class PartsTest < Minitest::Test
  include Exported

  SPECS = File.join(__dir__, "support/specs/parts")
  RECORDED = "#{SPECS}/Crossings.xml.gz"
  APP = <<~RUBY
    module Passes
      extend Pinky::Module
      exposes :issue
      exposes :use_rides, :see_pass, to: :flows
      class Issued < Pinky::Event; field :rides, Integer; end
      class Used < Pinky::Event; field :rides, Integer; end
      class Pass < Pinky::Aggregate
        field :rides, Integer, min: 0
        evolve do
          creates(Issued) { |event| new(rides: event.rides) }
          on(Used) { |pass, event| pass.with(rides: pass.rides - event.rides) }
        end
      end
      class Issue < Pinky::Operation
        creates Pass
        emits Issued
        input { field :rides, Integer, min: 1, max: 10 }
        def decide(input) = [Issued.new(rides: input.rides)]
      end
      class UseRides < Pinky::Operation
        changes Pass
        emits Used
        input { field :rides, Integer, min: 1, max: 20 }
        requires("it has the rides", refusal: :too_few) { |pass, input| pass.rides >= input.rides }
        def decide(_pass, input) = [Used.new(rides: input.rides)]
      end
      class SeePass < Pinky::Operation
        reads Pass
        answers :rides
      end
    end
    module Crossings
      extend Pinky::Module
      exposes :schedule, :board_with_pass, :fill
      class Scheduled < Pinky::Event; field :capacity, Integer; end
      class Boarded < Pinky::Event; field :passengers, Integer; end
      class Sailing < Pinky::Aggregate
        field :capacity, Integer, min: 1, max: 500
        field :aboard, Integer, min: 0
        evolve do
          creates(Scheduled) { |event| new(capacity: event.capacity, aboard: 0) }
          on(Boarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
        end
      end
      class Schedule < Pinky::Operation
        creates Sailing
        emits Scheduled
        input { field :capacity, Integer, min: 1, max: 500 }
        def decide(input) = [Scheduled.new(capacity: input.capacity)]
      end
      class Board < Pinky::Operation
        changes Sailing
        emits Boarded
        input { field :passengers, Integer, min: 1, max: 20 }
        requires("there is room", refusal: :full) { |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }
        def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]
      end
      class BoardWithPass < Pinky::Flow
        part Passes::UseRides, rides: :passengers
        part Board
      end
      class Fill < Pinky::Flow
        part Passes::SeePass, rides: :passengers
        part Board
      end
    end
  RUBY

  def self.recorded = @recorded ||= RecordedJava.spec("#{SPECS}/Crossings.tla", RECORDED, ["#{SPECS}/Crossings.tla", "#{LIBRARY}/Pinky.tla"], library: LIBRARY)

  # The right spec with these cases, and without the definitions in `without`.
  def spec(*cases, without: [])
    all = PartsTest.recorded.root.definitions
    right = all.take_while { |one| one.name != "Cases" }.reject { |one| without.include?(one.name) }
    planted = cases.to_h { |name| [name[/\A.+(?=__)/], all.find { |one| one.name == name } || flunk("no #{name}")] }.to_h { |name, one| [name, one.with(name:)] }
    definitions = right.map { |one| planted.delete(one.name) || one } + planted.values
    definitions = definitions.map { |one| one.with(body: named(one.body)) }
    PartsTest.recorded.with(modules: { "Crossings" => PartsTest.recorded.root.with(definitions:) })
  end

  # A case calls another one by the name that it takes the place of.
  def named(expression)
    value = expression.form == :call ? expression.value.sub(/__[a-z_]+\z/, "") : expression.value
    expression.with(value:, parts: expression.parts.map { |part| named(part) }, definitions: expression.definitions.map { |one| one.with(body: named(one.body)) })
  end

  def compare(*, changes: {}, search: false, **)
    modules = app(APP, changes)
    tries = tries(modules) if search
    Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Parts.of(spec(*, **), modules, folder: SPECS, solver:, tries:) }.to_h { |row| [row.name, row] }
  end

  def tries(modules)
    reached = Pinky::Internal::Proof::Reached.new
    bounds = Pinky::Internal::Search::BOUNDS.with(steps: 3, per_kind: 1)
    TLA::Conformance::Tries.new(reached, Pinky::Internal::Search.run(*modules, bounds:) { |system, steps| reached.add(system, steps) })
  end

  PARTS = %w[Board Passes_UseRides Passes_SeePass].freeze
  WHOLE = "Pinky can't compare a whole flow yet (#182): parts that are all done don't prove it, since what each one is given isn't compared"

  # Only this part is open, for this reason, and the flows that use it say so.
  def assert_open(name, words, *cases, status: :open, **)
    found = compare(*cases, **)
    assert_equal [status, []], [found.fetch(name).status, found.fetch(name).notes], cases.inspect
    assert found.fetch(name).reasons.any? { |reason| reason.match?(words) }, found.fetch(name).reasons.inspect
    (PARTS - [name]).each { |other| assert_equal :done, found.fetch(other).status, other }
    found
  end

  def test_each_part_that_does_what_its_operation_does_is_done
    found = compare

    assert_equal PARTS.to_h { |name| [name, [:done, [], []]] }, found.slice(*PARTS).transform_values { |row| [row.status, row.reasons, row.notes] }
    assert_equal PARTS + %w[BoardWithPass Fill], found.keys
  end

  # The prover can't follow this decide, so real calls are compared, from what the search of the app reached.
  def test_a_part_that_can_not_be_followed_is_searched
    hidden = ->(more) { { "[Boarded.new(passengers: input.passengers)]" => "[Boarded.new(passengers: input.passengers.digits.reverse.reduce(0) { |all, one| all * 10 + one }#{more})]" } }
    assert_equal :open, compare(changes: hidden.call("")).fetch("Board").status

    found = compare(changes: hidden.call(""), search: true)
    assert_equal [:searched, [], :done], [found.fetch("Board").status, found.fetch("Board").reasons, found.fetch("Passes_UseRides").status]
    assert_match(/calls tried, from the states of a search/, found.fetch("Board").searched.words)
    assert_includes found.fetch("BoardWithPass").reasons, "its part Board is searched"

    wrong = compare(changes: hidden.call(" + 1"), search: true).fetch("Board")
    assert_equal [:open, "Crossings::Board"], [wrong.status, wrong.run.steps.last.operation.to_s]
  end

  # A flow is never done, and names each of its parts.
  def test_parts_that_are_done_do_not_prove_a_flow
    found = compare

    assert_equal [:open, [WHOLE, "its part Passes_UseRides is done", "its part Board is done"].sort], found.fetch("BoardWithPass").then { |row| [row.status, row.reasons.sort] }
    assert_equal [:open, [WHOLE, "its part Passes_SeePass is done", "its part Board is done"].sort], found.fetch("Fill").then { |row| [row.status, row.reasons.sort] }
    assert_includes compare("Board_after__effect").fetch("Fill").reasons, "its part Board is open"
    # Nor does it read better than a part that isn't built.
    unbuilt = compare("Ghost_allowed__new", "Fill__ghost").fetch("Fill")
    assert_equal :not_built, unbuilt.status
    assert_includes unbuilt.reasons, "its part Ghost is not built"
  end

  def test_a_part_that_differs_is_open
    assert_open("Board", /\Athe code accepts, and the spec refuses with :full, /, "Board_allowed__guard")
    assert_open("Board", /\Athe state after isn't the spec's /, "Board_after__effect")
    assert_open("Passes_SeePass", /\Awhat it answers as rides isn't the spec's /, "Passes_SeePass_rides__answer")
    assert_open("Passes_SeePass", /\Athe state after isn't the spec's /, "Passes_SeePass_after__read")
  end

  # tickoff's, on #383: a part that reads the variable is right only when no earlier part has changed it, which nothing here shows.
  def test_a_part_that_reads_a_variable_by_its_name_is_open
    reads = ->(definition, name) { /\A#{definition} reads #{name} \(Crossings\.tla:\d+\), and a flow can start it from what an earlier part left: read before there/ }
    %w[stale stale_definition stale_let stale_domain].each { |one| assert_open("Board", reads.call("Board_allowed", "sailing"), "Board_allowed__#{one}", "Room_left__new") }
    # How the specs connect is checked first, and nothing in a part may say what happens to a variable.
    %w[Board_allowed__stale_primed Board_allowed__stale_unchanged Board_after__primed Passes_SeePass_rides__primed].each do |one|
      error = assert_raises(TLA::NoAnswer, one) { compare(one) }
      assert_match(/says what happens to a variable inside (a condition|the new value of another variable)/, error.message, one)
    end
    assert_open("Board", reads.call("Board_allowed", "passes_pass"), "Board_allowed__stale_other")
    %w[stale stale_value].each { |one| assert_open("Board", reads.call("Board_after", "sailing"), "Board_after__#{one}") }
    assert_open("Passes_SeePass", reads.call("Passes_SeePass_rides", "passes_pass"), "Passes_SeePass_rides__stale")
    assert_open("Passes_UseRides", reads.call("Passes_UseRides_allowed", "passes_pass"), "Passes_UseRides_allowed__stale")
    # Its twin gives `before` to another definition.
    assert_equal [:done, []], compare("Board_allowed__through", "Room_of__new").fetch("Board").then { |row| [row.status, row.reasons] }
  end

  # The export writes TRUE for a part without a condition. It refuses nothing, and it isn't a condition that lacks its label.
  def test_a_part_that_refuses_nothing_is_compared
    found = assert_open("Board", /\Athe code refuses with :full, and the spec allows it, /, "Board_allowed__nothing")

    assert found.fetch("Board").reasons.any? { |reason| reason.start_with?("the code refuses with :invalid_input, and the spec allows it") }
  end

  # An earlier part answers the passengers of Fill, so Board is asked for any number. The caller's are judged by the flow.
  def test_what_an_earlier_part_answers_can_be_any_value
    assert_open("Board", /\Athe code refuses with :invalid_input, and the spec allows it, .*input passengers 21\z/, "Board_allowed__limit")
  end

  # RFC 0016, "Flows": every copy is compared with the operation, so it can't drift.
  def test_a_copied_part_is_compared_with_the_other_modules_operation
    assert_open("Passes_UseRides", /\Athe code accepts, and the spec refuses with :too_few, /, "Passes_UseRides_allowed__copy")
    # The same mistake in the code and nowhere in the spec.
    assert_open("Passes_UseRides", /\Athe code refuses with :too_few, and the spec allows it, /, changes: { "pass.rides >= input.rides" => "pass.rides > input.rides" })
  end

  # Nothing is left out without a word.
  def test_a_part_that_is_not_whole_has_its_row
    assert_open("Ghost", /\Ano operation Ghost in the app\z/, "Ghost_allowed__new", status: :not_built)
    assert_open("Depart", /\Athe spec has Depart_after, and no Depart_allowed says when it is refused\z/, "Depart_after__new",
                changes: { "  class Board < Pinky::Operation" => "  class Depart < Pinky::Operation\n    changes Sailing\n    emits Boarded\n    def decide(_sailing, _input) = [Boarded.new(passengers: 1)]\n  end\n  class Board < Pinky::Operation" })
    assert_open("Board", /\Athe code changes a record, and the spec has no Board_after\z/, "Fill__inline", "BoardWithPass__inline", without: %w[Board_after])
    assert_open("Passes_SeePass", /\Aa later part takes what it answers as rides, and the spec has no Passes_SeePass_rides\z/, "Fill__no_answer", without: %w[Passes_SeePass_rides])
  end

  # What the export couldn't follow is open. A condition without a label is no answer (RFC 0016).
  def test_what_is_not_written_is_open_and_never_done
    assert_open("Board", /\ABoard_after takes any_aboard, and Board_allowed doesn't, so nothing was compared\z/, "Board_after__any", "Fill__any", "BoardWithPass__any")
    assert_open("Board", /\Aa person still has to write what the export couldn't follow: app\/crossings\.rb:12 /, "Board_allowed__unwritten")
    assert_open("Passes_SeePass", /\Aa person still has to write what the export couldn't follow: app\/passes\.rb:9 /, "Passes_SeePass_rides__unwritten")
    error = assert_raises(TLA::NoAnswer) { compare("Board_allowed__unlabelled") }
    assert_match(/a condition without a label/, error.message)
  end
end
