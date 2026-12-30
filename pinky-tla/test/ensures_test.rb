# frozen_string_literal: true

require "minitest/autorun"
require "digest"
require "zlib"
require "pinky/internal/tla/conformance/promises"
require_relative "support/exported"

# Postconditions in support/specs/ensures against the app below. The spec is its own export, and then each case under the name that it takes
# the place of. It is recorded, so no test starts Java. After a change to it: RECORD=1.
class EnsuresTest < Minitest::Test
  include Exported

  SPECS = File.join(__dir__, "support/specs/ensures")
  RECORDED = "#{SPECS}/Crossings.xml.gz"
  APP = <<~RUBY
    module Passes
      extend Pinky::Module
      exposes :use_rides, to: :flows
      class Issued < Pinky::Event; field :rides, Integer; end
      class Used < Pinky::Event; field :rides, Integer; end
      class Pass < Pinky::Aggregate
        field :rides, Integer, min: 0
        invariant("a pass is for ten rides", refusal: :too_many) { |pass| pass.rides <= 10 }
        evolve do
          creates(Issued) { |event| new(rides: event.rides) }
          on(Used) { |pass, event| pass.with(rides: pass.rides - event.rides) }
        end
      end
      class UseRides < Pinky::Operation
        changes Pass
        emits Used
        input { field :rides, Integer, min: 1, max: 20 }
        requires("it has the rides", refusal: :too_few) { |pass, input| pass.rides >= input.rides }
        def decide(_pass, input) = [Used.new(rides: input.rides)]
      end
    end
    module Crossings
      extend Pinky::Module
      exposes :schedule, :board_with_pass, :depart
      class Scheduled < Pinky::Event; field :capacity, Integer; field :name, String; end
      class Boarded < Pinky::Event; field :passengers, Integer; end
      class Departed < Pinky::Event; end
      class Sailing < Pinky::Aggregate
        field :capacity, Integer, min: 1, max: 500
        field :aboard, Integer, min: 0
        field :crew, Integer, min: 0, max: 9
        field :name, String
        machine :status, refusal: :not_boarding do
          on Scheduled, to: :boarding
          on Boarded, from: :boarding
          on Departed, from: :boarding, to: :departed
        end
        invariant("nobody stands", refusal: :full) { |sailing| sailing.aboard <= sailing.capacity }
        invariant("the crew has a boat of ten", refusal: :small) { |sailing| sailing.capacity >= 10 }
        evolve do
          creates(Scheduled) { |event| new(capacity: event.capacity, aboard: 0, crew: 2, name: event.name) }
          on(Boarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
          on(Departed) { |sailing, _| sailing }
        end
      end
      class Schedule < Pinky::Operation
        creates Sailing
        emits Scheduled
        input { field :capacity, Integer, min: 10, max: 500; field :name, String }
        def decide(input) = [Scheduled.new(capacity: input.capacity, name: input.name)]
      end
      class Board < Pinky::Operation
        changes Sailing
        emits Boarded
        input { field :passengers, Integer, min: 1, max: 20 }
        requires("there is room", refusal: :full) { |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }
        def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]
      end
      class Depart < Pinky::Operation
        changes Sailing
        emits Departed
        def decide(_sailing, _input) = [Departed.new]
      end
      class BoardWithPass < Pinky::Flow
        part Passes::UseRides, rides: :passengers
        part Board
      end
    end
  RUBY

  def self.recorded
    @recorded ||= begin
      files = ["#{SPECS}/Crossings.tla", "#{LIBRARY}/Pinky.tla"]
      fingerprint = Digest::SHA256.hexdigest(files.map { |file| File.read(file) }.join)
      record(fingerprint) if ENV["RECORD"]
      comment, xml = Zlib::GzipReader.open(RECORDED) { |file| [file.comment, file.read] }
      raise "#{files.first} changed since it was recorded.\nNext: run this file once with RECORD=1 and a Java." if comment != fingerprint

      sany = Object.new
      sany.define_singleton_method(:xml) { |*, **| xml }
      sany.define_singleton_method(:library) { LIBRARY }
      TLA::Reader.new(nil, sany:).read(files.first)
    end
  end

  def self.record(fingerprint)
    java = TLA::Java.find
    xml = TLA::SANY.new(java, tools: TLA::Tools.new(java, library: LIBRARY)).xml("#{SPECS}/Crossings.tla")
    Zlib::GzipWriter.open(RECORDED) do |file|
      file.comment = fingerprint
      file.mtime = 1
      file.write(xml)
    end
  end

  # The export with these cases. `__new` ones are what a case calls.
  def spec(*cases)
    all = EnsuresTest.recorded.root.definitions
    planted = all.select { |one| cases.include?(one.name) || one.name.end_with?("__new") }
    assert_equal cases.sort, planted.map(&:name).reject { |name| name.end_with?("__new") }.sort
    definitions = [*all.take_while { |one| one.name != "Cases" }, *planted.map { |one| one.name.end_with?("__new") ? one : one.with(name: one.name[/\A.+(?=__)/]) }]
    EnsuresTest.recorded.with(modules: { "Crossings" => EnsuresTest.recorded.root.with(definitions:) })
  end

  def compare(*cases, changes: {})
    modules = app(APP, changes)
    rows = Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Promises.of(spec(*cases), modules, folder: SPECS, solver:) }
    rows.select { |row| row.name.end_with?("_ensures") }.to_h { |row| [row.name, row] }
  end

  def board(name, **) = compare("Board_ensures__#{name}", **).fetch("Board_ensures")

  SAILING = ["nobody stands", "the crew has a boat of ten"].freeze

  def test_a_postcondition_that_every_accepted_call_keeps_is_done
    rows = compare("Board_ensures__right", "Schedule_ensures__right", "Depart_ensures__right", "Passes_UseRides_ensures__right")
    assert_equal %w[Board_ensures Depart_ensures Passes_UseRides_ensures Schedule_ensures], rows.keys.sort
    rows.each_value { |row| assert_equal [:done, [], [], nil], [row.status, row.reasons, row.notes, row.checks_nothing], row.name }
    assert_equal SAILING, rows.fetch("Board_ensures").rests_on.map(&:sentence)
    # A creation starts from nothing.
    assert_empty rows.fetch("Schedule_ensures").rests_on
    %w[called state_given let premise].each { |name| assert_equal [:done, [], nil], board(name).then { |row| [row.status, row.reasons, row.checks_nothing] }, name }
  end

  # RFC 0016: the action can have the same mistake, so only the postcondition shows it.
  def test_a_mistake_at_ten_that_no_tried_value_shows
    row = board("right", changes: { "[Boarded.new(passengers: input.passengers)]" => "[Boarded.new(passengers: input.passengers == 10 ? 0 : input.passengers)]" })
    assert_equal :open, row.status
    assert_match(/\Aan accepted call of Crossings::\w+ breaks it, .*input passengers 10.*in the status boarding\. No run is known to reach it\z/, row.reasons.first)
    assert_equal :untold, row.checks_nothing
  end

  def test_a_postcondition_that_an_accepted_call_breaks_is_open_with_that_call
    assert_match(/input passengers 1\b/, board("off_by_one").reasons.first)
    assert_equal :open, board("swapped").status
    rows = compare("Schedule_ensures__wrong", "Depart_ensures__wrong")
    assert_equal %i[open open], rows.values.map(&:status)
    # From nothing, so the values are a run.
    assert_match(/\Aan accepted call of Crossings::\w+ breaks it, .*input capacity 10[^.]*\z/, rows.fetch("Schedule_ensures").reasons.first)
  end

  # Boarding is right from the first status, and only from the second one does a call break it.
  def test_every_status_that_a_call_can_start_from_is_tried
    row = board("no_premise_state", changes: { "on Boarded, from: :boarding" => "on Boarded, from: :boarding\n      on Boarded, from: :departed" })
    assert_equal :open, row.status
    assert_match(/\Aan accepted call of Crossings::\w+ breaks it, .*in the status departed/, row.reasons.first)
  end

  # Such a row never reads "proved" (#172), and #183 reads the field.
  def test_a_postcondition_that_checks_nothing_says_so
    { "never_false" => :never_false, "no_premise" => :premise_never_true, "no_premise_state" => :premise_never_true, "unasked" => :premise_never_true, "untold" => :untold }.each do |name, nothing|
      row = board(name)
      assert_equal [:done, nothing, 1], [row.status, row.checks_nothing, row.notes.size], name
    end
  end

  OPEN = {
    "whole" => /it uses (after|before) as a whole/, "variable" => /something else than before\[sailing_id\] or after\[sailing_id\]/, "variable_let" => /sailing as a whole isn't/,
    "primed" => /something else than before/, "value" => /it is a value, and neither true nor false/, "id" => /it uses the id by itself/, "at_input" => /something else than before/, "input_at" => /something else than before/, "all" => /\\A inside a rule isn't/, "constant" => /the constant BoardWithPass_passengers/,
    "called_wrong" => /something else than before/, "divides" => /no value there: \\div by a number that isn't above 0/, "unwritten" => %r{still has to write NotFollowed: app/crossings\.rb:1},
    "other_way" => /it takes after, before first/, "other_names" => /it takes was, now first/, "other_input" => /the spec takes sailing_id, people, and the code takes sailing_id, passengers/,
    "fewer" => /the spec takes sailing_id, and the code takes/
  }.freeze

  def test_what_is_not_compared_is_open_with_its_reason
    OPEN.each do |name, reason|
      row = board(name)
      assert_equal [:open, :untold], [row.status, row.checks_nothing], name
      assert_match(reason, row.reasons.join("; "), name)
    end
    assert_equal [:not_built, "the code has no field lifeboats in before[sailing_id] or after[sailing_id]"], board("field").then { |row| [row.status, row.reasons.first[/.*(?= \()/]] }
    assert_equal :design_only, board("later").status
  end

  def test_before_a_creation_there_is_no_record
    row = compare("Schedule_ensures__before").fetch("Schedule_ensures")
    assert_equal :open, row.status
    assert_match(/a store that has nothing for/, row.reasons.first)
  end

  def test_a_flow_and_what_the_app_does_not_have
    rows = compare("BoardWithPass_ensures__flow", "Fly_ensures__unknown")
    assert_equal [:open, ["Pinky can't compare the postcondition of a flow yet (#182)"]], rows.fetch("BoardWithPass_ensures").then { |row| [row.status, row.reasons] }
    assert_equal [:not_built, ["no operation and no flow Fly in the app"]], rows.fetch("Fly_ensures").then { |row| [row.status, row.reasons] }
  end

  def test_an_operation_that_no_call_gets_through_shows_nothing
    row = board("right", changes: { "sailing.capacity - sailing.aboard >= input.passengers }" => "sailing.capacity < 10 }" })
    assert_equal [:open, ["no call got through, so nothing was compared"]], [row.status, row.reasons]
  end

  # What the code gets wrong by itself isn't hidden.
  def test_an_operation_that_fails_is_open
    row = board("right", changes: { "[Boarded.new(passengers: input.passengers)]" => "input.passengers == 7 ? [] + nil : [Boarded.new(passengers: input.passengers)]" })
    assert_equal :open, row.status
    assert_match(/Pinky can't follow it: Ruby raises a TypeError.*crossings\.rb:/, row.reasons.join)
  end

  # One walk serves everything that is asked of an operation, and each check says what it finds by itself.
  def test_one_walk_answers_each_check
    aboard = ->(state, step) { state.at(step.id).at("aboard") }
    grows = ->(step) { aboard.call(step.after, step) > aboard.call(step.before, step) }
    few = ->(step) { step.values.fetch(:passengers) < 20 }
    no_value = ->(step) { step.values.fetch(:passengers) != 3 || raise(TLA::Evaluator::Unevaluated.new("nothing", unit: "Crossings", line: 7)) }
    all, paths = follow(grows, few, no_value)
    assert_equal [], all[0].reasons
    assert_match(/an accepted call of Crossings::Board breaks it, .*input passengers 20/, all[1].reasons.first)
    assert_equal ["the spec has no value there: nothing, at Crossings.tla:7"], all[2].reasons
    assert_equal follow(grows).last, follow(grows, grows).last
    assert_operator paths, :>, 0

    # What Pinky can't follow in one of them says nothing of the others.
    all, = follow(grows, ->(step) { step.values.fetch(:passengers).to_s.length > 5 })
    assert_equal [], all[0].reasons
    assert_match(/Pinky can't follow it/, all[1].reasons.first)
  end

  def follow(*checks)
    operation = app(APP).last.const_get(:Board)
    Pinky::Internal::Prover::Solver.open do |solver|
      steps = TLA::Conformance::Steps.new(EnsuresTest.recorded, solver)
      tallies = checks.map do |holds|
        tally = TLA::Conformance::Tally.new(solver, [])
        steps.ask(operation, TLA::Conformance::Steps::Check.new(tally:, holds: ->(_, step) { holds.call(step) }))
        tally
      end
      steps.follow
      [tallies, steps.paths(operation)]
    end
  end
end
