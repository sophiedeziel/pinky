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
      extend Pinky::Module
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
    bounds = Pinky::Internal::Search::BOUNDS.with(steps: 2, per_kind: 2, **search)
    TLA::Conformance::Tries.new(reached, Pinky::Internal::Search.run(*modules, bounds:) { |system, steps| reached.add(system, steps) })
  end

  def test_probe
    rows = compare(rules: %w[Tally Fits Named Sold])
    rows.each_value { |row| pp [row.name, row.status, row.reasons, row.notes, row.run&.steps&.map { |s| [s.operation.to_s, s.values] }] }
  end
end
