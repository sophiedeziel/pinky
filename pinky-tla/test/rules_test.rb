# frozen_string_literal: true

require "minitest/autorun"
require "digest"
require "zlib"
require "pinky/internal/tla/conformance/promises"
require_relative "support/exported"

# The rules in support/specs/rules against the app below: its own export, its requirements, and then each case by its name. The spec is
# recorded, so no test starts Java. After a change to it: RECORD=1.
class RulesTest < Minitest::Test
  include Exported

  SPECS = File.join(__dir__, "support/specs/rules")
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
      files = ["#{SPECS}/Crossings.tla", "#{SPECS}/CrossingsRequirements.tla", "#{LIBRARY}/Pinky.tla"]
      fingerprint = Digest::SHA256.hexdigest(files.map { |file| File.read(file) }.join)
      record(fingerprint) if ENV["RECORD"]
      comment, xml = Zlib::GzipReader.open(RECORDED) { |file| [file.comment, file.read] }
      raise "A spec in #{SPECS} changed since it was recorded.\nNext: run this file once with RECORD=1 and a Java." if comment != fingerprint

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

  # The cases whose names start so, with the rules of the export and of the requirements.
  # With `only`, just these of them.
  def compare(start, only: nil, changes: {}, spec: RulesTest.recorded)
    left = %w[Listed_ Broken_ Empty_ Off_ Step_] - [start]
    root = spec.root.with(definitions: spec.root.definitions.reject { |one| one.name.start_with?(*left) || (only && one.name.start_with?(start) && !only.include?(one.name)) })
    modules = app(APP, changes)
    rows = Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Promises.of(spec.with(modules: spec.modules.merge("Crossings" => root)), modules, folder: SPECS, solver:) }
    rows.to_h { |row| [row.name, row] }
  end

  SAILING = ["nobody stands", "the crew has a boat of ten"].freeze
  PASS = "a pass is for ten rides"

  def test_a_rule_that_every_record_keeps_is_done_and_says_what_it_rests_on
    rows = compare("Listed_").select { |name, _| name.start_with?("Listed_", "Sailing_", "Passes_") }
    assert_equal 13, rows.size
    rows.each_value { |row| assert_equal [:done, [], [], nil], [row.status, row.reasons, row.notes, row.checks_nothing], row.name }
    assert_equal SAILING, rows.fetch("Listed_called").rests_on.map(&:sentence)
    assert_equal [*SAILING, PASS], rows.fetch("Listed_joined").rests_on.map(&:sentence)
  end

  # Fields has no row: Declared compares the sets in it.
  def test_the_sets_of_records_are_no_rule
    refute_includes compare("Sailing_").keys, "Fields"
  end

  def test_a_rule_that_an_allowed_record_breaks_is_open_with_that_record
    rows = compare("Broken_").select { |name, _| name.start_with?("Broken_") }
    assert_equal 9, rows.size
    rows.each_value do |row|
      assert_equal [:open, :untold], [row.status, row.checks_nothing], row.name
      assert_match(/\Athe module's rules allow a \w+ that breaks it, for example with state \w+ \d+.*No run is known to reach it\z/, row.reasons.first, row.name)
    end
    assert_match(/state capacity 10, state aboard 10,.*in the status boarding/, rows.fetch("Broken_over").reasons.first)
    assert_match(/in the status departed/, rows.fetch("Broken_status").reasons.join)
    assert_match(/allow a Pass .*state rides 10/, rows.fetch("Broken_second").reasons.join)
  end

  # Such a rule is never proved (#172), whatever the module's rules reach. #183 reads the field.
  def test_a_rule_that_checks_nothing_says_so
    rows = compare("Empty_").select { |name, _| name.start_with?("Empty_") && name != "Empty_text" }
    assert_equal({ "Empty_always" => :never_false, "Empty_status" => :never_false, "Empty_premise" => :premise_never_true, "Empty_second" => :premise_never_true,
                   "Empty_called" => :premise_never_true, "Empty_unasked" => :premise_never_true, "Empty_twice" => :premise_never_true,
                   "Empty_untold" => :untold }, rows.transform_values(&:checks_nothing))
    rows.each_value { |row| assert_equal [:done, 1], [row.status, row.notes.size], row.name }
  end

  CREW = /^( *)invariant\("the crew has.*\n/

  # The module's rule names every blank text of one character, so none is left. What Z3 finds is no real text, and shows nothing (#130).
  def test_a_text_that_can_not_exist_meets_no_premise
    listed = { CREW => "    invariant(\"the crew has a boat of ten\", refusal: :small) { |sailing| sailing.capacity >= 10 }\n    " \
                       "invariant(\"a name is no blank\", refusal: :blank) { |sailing| ![\"\\0\", *Pinky::Internal::Spaces::ALL].include?(sailing.name) }\n" }
    assert_equal [:done, nil], compare("Empty_").fetch("Empty_text").then { |row| [row.status, row.checks_nothing] }
    assert_equal [:done, :untold], compare("Empty_", changes: listed).fetch("Empty_text").then { |row| [row.status, row.checks_nothing] }
  end

  # Pinky can't follow this rule of the module, and only for a sailing that has departed. It isn't taken as true there.
  def test_a_module_rule_that_can_be_followed_in_one_status_only
    partly = { CREW => "    invariant(\"the crew has a boat of ten\", refusal: :small) { |sailing| sailing.capacity >= 10 }\n    " \
                       "invariant(\"no admin leaves\", refusal: :admin) { |sailing| sailing.status != :departed || sailing.name.downcase != \"admin\" }\n" }
    row = compare("Sailing_", changes: partly).fetch("Sailing_1")
    assert_equal [:done, [], [*SAILING, "no admin leaves"]], [row.status, row.reasons, row.rests_on.map(&:sentence)]
  end

  OFF = {
    "exists" => /it isn't \\A id \\in DOMAIN of one variable/, "two" => /\\A inside a rule isn't one of the forms/, "whole" => /sailing as a whole isn't/,
    "other" => /it reads something else than sailing\[id\]/, "id" => /it uses the id by itself/, "constant" => /the constant Schedule_capacity, whose value is in the \.cfg, isn't/,
    "state" => /it isn't \\A id/, "set" => /it isn't \\A id/, "let" => /DOMAIN isn't one of the forms/, "domain" => /something else than passes_pass\[id\]/, "domain_called" => /something else than passes_pass\[id\]/, "domain_named" => /it isn't \\A id/,
    "given" => /something else than sailing\[id\]/, "joined" => /it isn't \\A id/, "joined_true" => /it isn't \\A id/, "arms" => /a CASE of which no arm holds/,
    "arms_premise" => /a CASE of which no arm holds/, "inside" => /\\subseteq isn't one of the forms/, "or" => /it isn't \\A id/,
    "div" => /the spec has no value there: \\div by a number that isn't above 0/, "unwritten" => %r{still has to write NotFollowed: app/crossings\.rb:1}
  }.freeze

  def test_what_is_not_on_the_list_is_open_with_its_reason
    rows = compare("Off_")
    OFF.each do |name, reason|
      row = rows.fetch("Off_#{name}")
      assert_equal [:open, :untold], [row.status, row.checks_nothing], name
      assert_match(reason, row.reasons.join("; "), name)
    end
    assert_equal :not_built, rows.fetch("Off_field").status
    assert_match(/the code has no field lifeboats in sailing/, rows.fetch("Off_field").reasons.first)
    assert_equal %i[design_only design_only], rows.values_at("Off_run", "Off_later").map(&:status)
  end

  # Spare is another definition in Crossings, with which Needed_room would be broken.
  def test_a_name_in_the_requirements_means_what_it_does_there
    rows = compare("Needed_")
    assert_equal [:done, nil, "CrossingsRequirements"], rows.fetch("Needed_room").then { |row| [row.status, row.checks_nothing, row.unit] }
    assert_equal :open, rows.fetch("Needed_more").status
    assert_match(/state capacity 10,/, rows.fetch("Needed_more").reasons.first)
    assert_equal :design_only, rows.fetch("Needed_run").status
    assert_equal [:done, [], nil], rows.fetch("Needed_step").then { |row| [row.status, row.reasons, row.checks_nothing] }
    assert_equal :open, rows.fetch("Needed_step_wrong").status
  end

  # Its `with` is what is written after WITH.
  def again(instance, **changes) = TLA::Spec::Instance.new(**instance.to_h, **changes)

  def test_requirements_that_are_used_in_another_way_are_not_compared
    spec = RulesTest.recorded
    one = spec.root.instances.fetch(0)
    with = ->(root: spec.root, **others) { compare("Needed_", spec: spec.with(modules: spec.modules.merge("Crossings" => root, **others))) }
    instances = ->(*all) { spec.root.with(instances: all) }

    twice = with.call(root: instances.call(one, again(one, name: "Again"))).fetch("Needed_room")
    assert_equal :open, twice.status
    assert_match(/is used 2 times/, twice.reasons.join)

    # How the specs connect is checked first. It refuses a variable or a constant that is given anything but itself, and an INSTANCE elsewhere.
    { "sailing" => one.with.fetch("passes_pass"), "Schedule_capacity" => one.with.fetch("Schedule_capacity").with(value: "Passes_Pass_rides"),
      "passes_pass" => one.with.fetch("passes_pass").with(form: :tuple, value: nil) }.each do |name, value|
      error = assert_raises(TLA::NoAnswer, name) { with.call(root: instances.call(again(one, with: one.with.merge(name => value)))) }
      assert_match(/CrossingsRequirements is given .* for #{name}, and it should be #{name}/, error.message)
    end
    between = TLA::Spec::Unit.new(name: "Between", extends: [], constants: spec.root.constants, variables: spec.root.variables, assumptions: [], definitions: [], instances: [one])
    [[], [one]].each do |own|
      assert_raises(TLA::NoAnswer) { with.call(root: spec.root.with(extends: [*spec.root.extends, "Between"], instances: own), "Between" => between) }
      bare = between.with(constants: {}, variables: {})
      error = assert_raises(TLA::NoAnswer) { with.call(root: spec.root.with(extends: [*spec.root.extends, "Between"], instances: own), "Between" => bare) }
      assert_match(/Between/, error.message)
    end
  end

  # Every rule about a step, compared once: it takes a while.
  def steps
    rows = RulesTest.instance_variable_get(:@steps) || compare("Step_")
    RulesTest.instance_variable_set(:@steps, rows)
  end

  STEPS = %w[kept grows final called given let named joined listed two pass].freeze

  def test_a_rule_about_a_step_that_every_change_keeps_is_done
    rows = steps
    STEPS.each { |name| assert_equal [:done, [], [], nil], rows.fetch("Step_#{name}").then { |row| [row.status, row.reasons, row.notes, row.checks_nothing] }, name }
    assert_equal SAILING, rows.fetch("Step_kept").rests_on.map(&:sentence)
    assert_equal [*SAILING, PASS], rows.fetch("Step_two").rests_on.map(&:sentence)
  end

  def test_a_rule_about_a_step_that_a_change_breaks_is_open_with_that_call
    rows = steps
    { "aboard" => /call of Crossings::Board breaks it, .*in the status boarding\. No run is known/, "few" => /Crossings::Board breaks it, .*input passengers 20/,
      "status" => /call of Crossings::Depart breaks it/, "alone" => /a step that leaves this Sailing as it is breaks it/, "second" => /call of Passes::UseRides breaks it/ }.each do |name, reason|
      row = rows.fetch("Step_broken_#{name}")
      assert_equal [:open, :untold], [row.status, row.checks_nothing], name
      assert_match(reason, row.reasons.join("; "), name)
    end
  end

  def test_a_rule_about_a_step_that_checks_nothing_says_so
    rows = steps
    { "empty" => :never_false, "empty_premise" => :premise_never_true, "empty_status" => :premise_never_true }.each do |name, nothing|
      assert_equal [:done, nothing, 1], rows.fetch("Step_#{name}").then { |row| [row.status, row.checks_nothing, row.notes.size] }, name
    end
  end

  STEPS_OFF = {
    "whole" => /sailing', the state after a step, isn't one of the forms/, "domain" => /it uses the id by itself|DOMAIN isn't one of the forms/, "other" => /something else than sailing\[id\] or sailing'\[id\]/,
    "two" => /\\A inside a rule isn't/, "after" => /it isn't \\A id \\in DOMAIN of one variable/, "let_through" => /a step that changes only sailing is let through: write sailing after the \]_/,
    "nothing" => /a step that changes only sailing is let through/, "first" => /it isn't \[\]\[/, "not" => /it isn't \[\]\[/, "constant" => /the constant Schedule_capacity/,
    "divides" => /the spec has no value there: \\div by a number that isn't above 0/, "unwritten" => /still has to write NotFollowed/
  }.freeze

  def test_a_rule_about_a_step_that_is_not_on_the_list_is_open
    rows = steps
    STEPS_OFF.each do |name, reason|
      row = rows.fetch("Step_off_#{name}")
      assert_equal [:open, :untold], [row.status, row.checks_nothing], name
      assert_match(reason, row.reasons.join("; "), name)
    end
    %w[action unchanged].each { |name| assert_equal :open, rows.fetch("Step_off_#{name}").status, name }
    assert_equal :not_built, rows.fetch("Step_off_field").status
    assert_equal :design_only, rows.fetch("Step_off_later").status
  end

  # Contents takes such a definition for no rule, so it has no row. The list refuses it too.
  def test_the_state_after_a_step_is_read_only_in_a_rule_about_a_step
    spec = RulesTest.recorded
    form = TLA::Conformance::RuleForm.new(TLA::Contents::Text.new(spec), { "sailing" => %w[capacity] })
    primed, right = %w[Step_primed Step_called].map { |name| spec.root.definitions.find { |one| one.name == name } }
    error = assert_raises(TLA::Conformance::RuleForm::Unlisted) { form.read(primed) }
    assert_match(/it reads something else than sailing\[id\]/, error.message)
    assert_equal ["sailing"], form.read_steps(right).map(&:variable)
    refute_includes steps.keys, "Step_primed"
  end

  # Boarding twice is two right steps. Together they add up to 40, and nothing compares that yet.
  def test_a_flow_that_changes_a_record_in_two_parts_leaves_it_open
    twice = { "  class BoardWithPass < Pinky::Flow" => "  class BoardTwice < Pinky::Flow\n    part Board\n    part Board, passengers: :others\n  end\n  class BoardWithPass < Pinky::Flow" }
    rows = compare("Step_", only: %w[Step_kept Step_two Step_pass], changes: twice)
    %w[kept two].each do |name|
      row = rows.fetch("Step_#{name}")
      assert_equal [:open, ["BoardTwice changes a Sailing in two parts, and two right steps can break it together. Pinky can't compare that yet (#182)"]], [row.status, row.reasons], name
    end
    assert_equal :done, rows.fetch("Step_pass").status
  end

  # RFC 0016's mistake at 10, which no tried value shows.
  def test_a_change_that_is_wrong_for_one_value_breaks_a_rule_about_a_step
    wrong = { "[Boarded.new(passengers: input.passengers)]" => "[Boarded.new(passengers: input.passengers == 10 && sailing.aboard > 0 ? -1 : input.passengers)]", "def decide(_sailing, input) = [Boarded" => "def decide(sailing, input) = [Boarded" }
    row = compare("Step_", only: %w[Step_grows], changes: wrong).fetch("Step_grows")
    assert_equal :open, row.status
    assert_match(/Crossings::Board breaks it, .*input passengers 10/, row.reasons.first)
  end

  def test_a_rule_about_a_step_that_no_call_makes_shows_nothing
    never = { "pass.rides >= input.rides }" => "pass.rides < 0 }" }
    assert_equal [:open, ["no accepted call changes a Pass, so nothing was compared"]], compare("Step_", only: %w[Step_pass], changes: never).fetch("Step_pass").then { |row| [row.status, row.reasons] }
  end

  # #183 takes the lowest level of what a row rests on. Nothing makes a pass here, so its rule is only checked at runtime.
  def test_a_row_names_a_rule_that_is_only_checked_at_runtime
    row = compare("Passes_Pass_1").fetch("Passes_Pass_1")
    assert_equal :done, row.status
    levels = Pinky::Internal::Proof.run(*@apps.map { |name| Object.const_get(name) }).levels.rules
    assert_equal [:runtime], row.rests_on.map { |rule| levels.find { |one| one.rule.equal?(rule) }.level }
  end

  # Without the app's rule, a record can break the spec's.
  def test_a_rule_that_the_module_does_not_have_is_open
    rows = compare("Sailing_", changes: { /^ *invariant\("the crew has.*\n/ => "" })
    assert_equal [:done, ["nobody stands"]], rows.fetch("Sailing_1").then { |row| [row.status, row.rests_on.map(&:sentence)] }
    assert_equal :open, rows.fetch("Sailing_2").status
  end
end
