# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/promises"
require "pinky/internal/tla/conformance/parts"
require_relative "support/exported"

# The rules about several aggregates in support/specs/across, one step at a time from the start states of the app below (#182, PR 3):
# its own export, its requirements, and then each case, in the place of the definition before its __. Only the rules that a test names
# are kept, since a rule that is compared limits the states made from the rules for the others. The spec is recorded, so no test starts
# Java. After a change to it: RECORD=1.
class AcrossTest < Minitest::Test
  include Exported

  SPECS = File.join(__dir__, "support/specs/across")
  RECORDED = "#{SPECS}/Crossings.xml.gz"
  APP = <<~RUBY
    module Crossings
      extend Pinky::BoundedContext
      exposes :schedule, :sell, :refund
      exposes :board, :issue, :see_ticket, :land, :tear, to: :flows
      class Scheduled < Pinky::Event; field :capacity, Integer; end
      class Boarded < Pinky::Event; field :passengers, Integer; end
      class Landed < Pinky::Event; field :passengers, Integer; end
      class Issued < Pinky::Event; field :sailing_id, Pinky::Id; field :seats, Integer; end
      class Torn < Pinky::Event; end
      class Sailing < Pinky::Aggregate
        field :capacity, Integer, min: 1, max: 9
        field :aboard, Integer, min: 0
        invariant("nobody stands", refusal: :full) { |sailing| sailing.aboard <= sailing.capacity }
        evolve do
          creates(Scheduled) { |event| new(capacity: event.capacity, aboard: 0) }
          on(Boarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
          on(Landed) { |sailing, event| sailing.with(aboard: sailing.aboard - event.passengers) }
        end
      end
      class Ticket < Pinky::Aggregate
        field :sailing_id, Pinky::Id
        field :seats, Integer, min: 0, max: 2
        evolve do
          creates(Issued) { |event| new(sailing_id: event.sailing_id, seats: event.seats) }
          on(Torn) { |ticket, _| ticket.with(seats: 0) }
        end
      end
      class Schedule < Pinky::Operation
        creates Sailing
        emits Scheduled
        input { field :capacity, Integer, min: 1, max: 9 }
        def decide(input) = [Scheduled.new(capacity: input.capacity)]
      end
      class Board < Pinky::Operation
        changes Sailing
        emits Boarded
        input { field :passengers, Integer, min: 1, max: 2 }
        requires("there is room", refusal: :full) { |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }
        def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]
      end
      class Issue < Pinky::Operation
        creates Ticket
        emits Issued
        input { field :sailing_id, Pinky::Id; field :seats, Integer, min: 1, max: 2 }
        def decide(input) = [Issued.new(sailing_id: input.sailing_id, seats: input.seats)]
      end
      class Land < Pinky::Operation
        changes Sailing
        emits Landed
        input { field :passengers, Integer, min: 0, max: 2 }
        requires("they are aboard", refusal: :not_aboard) { |sailing, input| sailing.aboard >= input.passengers }
        def decide(_sailing, input) = [Landed.new(passengers: input.passengers)]
      end
      class SeeTicket < Pinky::Operation
        reads Ticket
        answers :sailing_id, :seats
      end
      class Tear < Pinky::Operation
        changes Ticket
        emits Torn
        def decide(_ticket, _input) = [Torn.new]
      end
      class Refund < Pinky::Flow
        part SeeTicket
        part Land, passengers: :seats
        part Tear
      end
      class Sell < Pinky::Flow
        part Board, passengers: :seats
        part Issue
        ensures("the seats are aboard") { |before, after, input| after.sailing.aboard == before.sailing.aboard + input.seats }
      end
    end
  RUBY
  RULES = %w[Tally Fits Named Sold Roomy].freeze

  def self.recorded
    @recorded ||= RecordedJava.spec("#{SPECS}/Crossings.tla", RECORDED, ["#{SPECS}/Crossings.tla", "#{SPECS}/CrossingsRequirements.tla", "#{LIBRARY}/Pinky.tla"], library: LIBRARY)
  end

  # The spec with these cases, and of the requirements only the rules in `rules`.
  def spec(*cases, rules:)
    modules = AcrossTest.recorded.modules.transform_values do |unit|
      all = unit.definitions
      right = all.take_while { |one| one.name != "Cases" }.reject { |one| one.name.include?("__") || (RULES.include?(one.name) && !rules.include?(one.name)) }
      planted = cases.filter_map { |name| all.find { |one| one.name == name } }.to_h { |one| [one.name[/\A.+(?=__)/], one.with(name: one.name[/\A.+(?=__)/])] }
      unit.with(definitions: right.map { |one| planted.delete(one.name) || one } + planted.values)
    end
    AcrossTest.recorded.with(modules:)
  end

  # `search` has the bounds of the app's search, or is false for no real calls.
  def compare(*cases, rules: [], changes: {}, search: {})
    modules = app(APP, changes)
    tries = tries(modules, search) if search
    rows = Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Promises.of(spec(*cases, rules:), modules, folder: SPECS, solver:, tries:) }
    rows.to_h { |row| [row.name, row] }
  end

  def tries(modules, search)
    reached = Pinky::Internal::Proof::Reached.new
    return TLA::Conformance::Tries.new(reached, nil) if search == :none

    bounds = Pinky::Internal::Search::BOUNDS.with(steps: 2, per_kind: 2, **search)
    TLA::Conformance::Tries.new(reached, Pinky::Internal::Search.run(*modules, bounds:) { |system, steps| reached.add(system, steps) })
  end

  ONE_STEP = /\Aone step from \d+ states, [\d,]+ calls of (?:this module|\w+): \d+ states that a run of the search reaches, and \d+ made from the rules\. It doesn't cover every run: /
  UNCONFIRMED = /, from a state made from the rules that no known run reaches: .*\. It is unconfirmed: the code may be wrong there, or a requirement is missing that says no run gets there\.\nNext: if a run can reach that state, correct the code\. If none can, a person writes the requirement that says so \(RFC 0016\)\.\z/
  # Board adds one more when three are aboard already: #153's bug at 3.
  AT_THREE = { "def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]" => "def decide(sailing, input) = [Boarded.new(passengers: input.passengers + (sailing.aboard == 3 ? 1 : 0))]" }.freeze

  def operations(row) = row.run.steps.map { |step| step.operation.to_s }

  # A rule about a state that reads two variables, one about a step over both, and a flow's postcondition: each is searched, one step
  # from the start states of the module. Without real calls, each is open, as before.
  def test_rules_about_several_aggregates_are_compared_one_step_at_a_time
    rows = compare(rules: %w[Tally Named Sold])

    %w[Tally Named Sold Sell_ensures].each do |name|
      row = rows.fetch(name)
      assert_equal [:searched, []], [row.status, row.reasons], name
      assert_match ONE_STEP, row.notes.first, name
      refute_match(/\Aevery run/, row.notes.first, name)
    end
    assert_equal ["nobody stands"], rows.fetch("Tally").rests_on.map(&:sentence)

    rows = compare(rules: %w[Tally Sold], search: false)
    assert_equal [:open, :open, :open], rows.values_at("Tally", "Sold", "Sell_ensures").map(&:status)
    assert_equal ["ticket as a whole isn't one of the forms that Pinky compares in a rule (CrossingsRequirements.tla:8)"], rows.fetch("Tally").reasons
    assert_equal ["Pinky compares the postcondition of a flow by real calls only, and none were given"], rows.fetch("Sell_ensures").reasons
  end

  # Only a search that found all its states lets a row say "every run within these limits" (#182, decision 3a).
  def test_every_run_only_from_a_search_that_found_all_its_states
    row = compare(rules: %w[Tally], search: { per_kind: 1, steps: 4 }).fetch("Tally")
    assert_equal [:searched, []], [row.status, row.reasons]
    assert_equal "every run within these limits: 1 of each kind and a few sample values per field. The search found all its 16 states, and from each one every call of this module was tried", row.notes.first
    # No state made from the rules is needed then.
    assert_equal [0, 16], [row.searched.made, row.searched.reached]
    # Only the calls that got through are compared (#421).
    assert_operator row.searched.compared, :>, 0
    assert_operator row.searched.compared, :<, row.searched.tried

    row = compare(rules: %w[Tally], search: { per_kind: 1, steps: 2 }).fetch("Tally")
    assert_equal :searched, row.status
    assert_match ONE_STEP, row.notes.first
  end

  # The page's row for #153: the search reaches three aboard in three steps, and the step after breaks the rule. Its twin: a search too
  # short to reach 3 says "one step from …", and never more. No state made from the rules has three aboard.
  def test_a_bug_at_three_is_found_with_its_run_and_missed_by_a_shorter_search
    row = compare(rules: %w[Tally], changes: AT_THREE, search: { steps: 3 }).fetch("Tally")
    assert_equal :open, row.status
    assert_equal "an accepted call of Crossings::Sell breaks it", row.reasons.first
    assert_equal ["Crossings::Schedule", "Crossings::Sell", "Crossings::Sell", "Crossings::Sell"], operations(row)

    row = compare(rules: %w[Tally], changes: AT_THREE, search: { steps: 2 }).fetch("Tally")
    assert_equal [:searched, []], [row.status, row.reasons]
    assert_match ONE_STEP, row.notes.first
    refute_match(/\Aevery run/, row.notes.first)
  end

  # The page's row "a design-only rule that hides another": a requirement that is design only never limits the states made from the
  # rules (RFC 0016), so the break of Fits from a state where the tally is wrong shows, unconfirmed. Its twin: the same tally, compared with
  # the code, limits them, and Fits says that it rests on it.
  def test_a_design_only_rule_never_limits_the_start_states
    rows = compare("Tally__design", rules: %w[Tally Fits])
    assert_equal :design_only, rows.fetch("Tally").status
    fits = rows.fetch("Fits")
    assert_equal [:open, nil], [fits.status, fits.run]
    assert_match(/\Aan accepted call of Crossings::Sell breaks it#{UNCONFIRMED.source}/, fits.reasons.first)

    rows = compare(rules: %w[Tally Fits])
    assert_equal [:searched, :searched], rows.values_at("Tally", "Fits").map(&:status)
    assert_includes rows.fetch("Fits").notes, "it rests on Tally, which was taken as true of each state made from the rules"
  end

  # The page's row "a rule that rests on another": both are tried on the same states and calls. When the code breaks the tally, which a run
  # shows, the tally limits no state, so Fits, which rested on it, isn't searched either.
  def test_a_rule_that_rests_on_a_broken_one_is_not_searched
    rows = compare(rules: %w[Tally Fits], changes: { "[Issued.new(sailing_id: input.sailing_id, seats: input.seats)]" => "[Issued.new(sailing_id: input.sailing_id, seats: 1)]" })
    tally = rows.fetch("Tally")
    assert_equal [:open, "a run of the search reaches a state that breaks it"], [tally.status, tally.reasons.first]
    assert_equal %w[Crossings::Schedule Crossings::Sell], operations(tally)
    fits = rows.fetch("Fits")
    assert_equal :open, fits.status
    assert_match UNCONFIRMED, fits.reasons.first
    refute fits.notes.any? { |one| one.include?("rests on") }
  end

  # A rule about a step over both variables: refunding a ticket gives its seats back, which a rule that says seats are never given back
  # breaks, with the run. Its twin, Sold, is searched above.
  def test_a_rule_about_a_step_over_several_variables_that_a_call_breaks
    row = compare("Sold__half", rules: %w[Sold]).fetch("Sold")
    assert_equal [:open, "an accepted call of Crossings::Refund breaks it"], [row.status, row.reasons.first]
    assert_equal "Crossings::Refund", operations(row).last
    # A refund of a torn ticket changes nothing, and [A]_v holds of a step that leaves v as it is.
    assert_equal [:searched, []], compare("Sold__moves", rules: %w[Sold]).fetch("Sold").then { |one| [one.status, one.reasons] }
  end

  # A check without a search hands over no state (pnk check --no-search, or no answer): nothing is played, and the row stays open.
  def test_without_a_search_nothing_is_played
    row = compare(search: :none).fetch("Sell_ensures")
    assert_equal [:open, nil], [row.status, row.searched]
  end

  # A flow's postcondition that the code doesn't keep is open with the run, and one that takes what no call gives is open with why.
  def test_a_flow_postcondition_that_a_call_breaks_is_open
    row = compare("Sell_ensures__wrong").fetch("Sell_ensures")
    assert_equal [:open, "an accepted call of Crossings::Sell breaks it"], [row.status, row.reasons.first]
    assert_equal 2, row.run.steps.last.values.fetch(:seats)

    # A flow that no call gets through, where other calls do, compared nothing.
    shut = { "{ |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }" => "{ |_sailing, _input| false }" }
    row = compare(changes: shut).fetch("Sell_ensures")
    assert_equal [:open, ["none of the calls tried got through, so nothing was compared"]], [row.status, row.reasons]
    assert_operator row.searched.tried, :>, 0
    assert_equal 0, row.searched.compared

    # An id that a part answers is given by its name in the flow.
    row = compare("Refund_ensures__answered").fetch("Refund_ensures")
    assert_equal [:searched, []], [row.status, row.reasons]

    row = compare("Sell_ensures__unknown").fetch("Sell_ensures")
    assert_equal [:open, ["the spec has no value there: price, which no call of Crossings::Sell gives"]], [row.status, row.reasons]
  end

  # #459: a ticket made from the rules names a sailing that no record is, and Refund reads it. The store of the start is known whole, so the
  # spec can say that there is no such sailing. Land is hidden from the prover, so Refund is played whole.
  def test_a_whole_flow_knows_the_ids_that_a_record_names
    hidden = { "def decide(_sailing, input) = [Landed.new(passengers: input.passengers)]" => "def decide(sailing, input) = [Landed.new(passengers: input.passengers.digits.reverse.reduce(0) { |all, one| all * 10 + one })]" }
    modules = app(APP, hidden)
    rows = Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Parts.of(spec(rules: []), modules, folder: SPECS, solver:, tries: tries(modules, { steps: 1 })) }.to_h { |one| [one.name, one] }

    assert_equal :searched, rows.fetch("Land").status
    refund = rows.fetch("Refund")
    assert_equal [:searched, []], [refund.status, refund.reasons]
    assert_operator refund.searched.made, :>, 0
  end
end
