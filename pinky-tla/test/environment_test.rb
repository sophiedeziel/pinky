# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/environment"
require "pinky/internal/tla/conformance/promises"
require_relative "support/exported"

# What Environment says of the other modules, against support/specs/environment/Crossings.tla, the export of the app below. Crew has no
# spec, so its calls are Neighbours_change there. Each case puts one definition in the place of the right one. The spec is recorded, so no
# test starts Java. After a change to it: RECORD=1.
class EnvironmentTest < Minitest::Test
  include Exported

  SPECS = File.join(__dir__, "support/specs/environment")
  RECORDED = "#{SPECS}/Crossings.xml.gz"
  APP = <<~RUBY
    module Crew
      extend Pinky::BoundedContext
      exposes :join, :rename, :rename_both, :retire
      exposes :leave, to: :flows
      class Joined < Pinky::Event; field :name, String; end
      class Renamed < Pinky::Event; field :name, String; end
      class Left < Pinky::Event; end
      class Member < Pinky::Aggregate
        field :name, String
        invariant("a member has a name") { |member| member.name != "" }
        evolve do
          creates(Joined) { |event| new(name: event.name) }
          on(Renamed) { |member, event| member.with(name: event.name) }
          on Left
        end
        machine :status, refusal: :gone, next: "Pick another one." do
          on Joined, to: :active
          on Renamed, from: :active, to: :active
          on Left, from: :active, to: :left
        end
      end
      class Join < Pinky::Operation
        creates Member
        emits Joined
        input { field :name, String }
        requires("a name", refusal: :blank) { |input| input.name != "" }
        def decide(input) = [Joined.new(name: input.name)]
      end
      class Rename < Pinky::Operation
        changes Member
        emits Renamed
        input { field :name, String }
        requires("a name", refusal: :blank) { |_member, input| input.name != "" }
        def decide(_member, input) = [Renamed.new(name: input.name)]
      end
      class Leave < Pinky::Operation
        changes Member
        emits Left
        def decide(_member, _input) = [Left.new]
      end
      class Retire < Pinky::Flow
        part Leave
      end
      class RenameBoth < Pinky::Flow
        part Rename, member_id: :first_id, name: :first_name
        part Rename, member_id: :second_id, name: :second_name
      end
    end
    module Crossings
      extend Pinky::BoundedContext
      exposes :schedule, :staff
      class Scheduled < Pinky::Event; field :capacity, Integer; end
      class Staffed < Pinky::Event; end
      class Sailing < Pinky::Aggregate
        field :capacity, Integer, min: 1, max: 500
        field :crew, Integer, min: 0
        evolve do
          creates(Scheduled) { |event| new(capacity: event.capacity, crew: 0) }
          on(Staffed) { |sailing, _event| sailing.with(crew: sailing.crew + 1) }
        end
      end
      class Schedule < Pinky::Operation
        creates Sailing
        emits Scheduled
        input { field :capacity, Integer, min: 1, max: 500 }
        def decide(input) = [Scheduled.new(capacity: input.capacity)]
      end
      class AddCrew < Pinky::Operation
        changes Sailing
        emits Staffed
        def decide(_sailing, _input) = [Staffed.new]
      end
      class Staff < Pinky::Flow
        part Crew::Leave
        part AddCrew
      end
    end
  RUBY

  def self.recorded = @recorded ||= RecordedJava.spec("#{SPECS}/Crossings.tla", RECORDED, ["#{SPECS}/Crossings.tla", "#{LIBRARY}/Pinky.tla"], library: LIBRARY)

  # The right spec with these cases.
  def spec(*cases)
    all = EnvironmentTest.recorded.root.definitions
    right = all.take_while { |one| one.name != "Cases" }
    planted = cases.to_h { |name| [name[/\A.+(?=__)/], all.find { |one| one.name == name } || flunk("no #{name}")] }.to_h { |name, one| [name, one.with(name:)] }
    EnvironmentTest.recorded.with(modules: { "Crossings" => EnvironmentTest.recorded.root.with(definitions: right.map { |one| planted.delete(one.name) || one } + planted.values) })
  end

  # The real calls of the app's own search, with a third name, so that a rename changes a record.
  def tries(modules)
    reached = Pinky::Internal::Proof::Reached.new
    bounds = Pinky::Internal::Search::BOUNDS.with(steps: 3, per_kind: 2, strings: ["", "a", "b"])
    TLA::Conformance::Tries.new(reached, Pinky::Internal::Search.run(*modules, bounds:) { |system, steps| reached.add(system, steps) })
  end

  def rows(*cases, search: true)
    modules = app(APP)
    TLA::Conformance::Environment.of(spec(*cases), modules, folder: SPECS, tries: (tries(modules) if search)).to_h { |row| [row.name, row] }
  end

  def neighbours(*, **) = rows(*, **).fetch("Neighbours_change")

  # Neighbours_change as the export writes it is read: it names the calls behind it and holds its rules against the code's records.
  def test_the_export_s_neighbours_are_read_and_no_call_is_played
    row = neighbours

    assert_equal [:searched, []], [row.status, row.reasons]
    assert_match(/by reading: the calls of other modules that write these records are Join, Rename, RenameBoth and Retire, and none of them changes anything else that the spec has. No call was played/, row.notes.fetch(0))
    assert_match(/no better than the level that their own module's check gives them: "a member has a name"/, row.notes.fetch(1))
    assert_match(/\ACrew_Member_rules allows each of the \d+ records of Member that the search reached or that were made from the code's rules\z/, row.notes.fetch(2))
    assert_nil row.run
  end

  # The design page's test for #182: a flow of another module that changes two records at once. An environment that changes one at a
  # time doesn't allow that step, and the row shows the run that leads to it.
  def test_a_flow_that_changes_two_records_at_once_breaks_one_at_a_time
    row = neighbours("Neighbours_change__one_at_a_time")

    assert_equal :open, row.status
    assert_equal ["RenameBoth changes 2 records of crew_member at once, and Neighbours_change changes one at a time"], row.reasons
    assert_equal ["it is narrower than what the export writes: it changes one record of crew_member at a time, and one call may change several"], row.notes
    assert_equal Crew::RenameBoth, row.run.steps.last.operation
  end

  # Its twin: the export's Neighbours_change allows the same steps, when they are played too.
  def test_the_export_s_neighbours_allow_each_step_of_the_other_modules
    modules = app(APP)
    connection = TLA::Connection.new(spec, modules)
    connection.asked(SPECS)
    row = TLA::Conformance::Environment.new(spec, modules, [], ["is played here"], tries(modules)).rows.first

    assert_equal [:searched, []], [row.status, row.reasons]
    assert_match(/Join, Rename, RenameBoth and Retire: [\d,]+ of [\d,]+ of their calls tried, and each step that the code took is one that it allows/, row.notes.last)
  end

  def test_a_status_that_is_missing_is_compared_with_the_code
    row = neighbours("Crew_Member_any__never_leaves")

    assert_equal [:open, ["Retire leaves a record of crew_member whose status is \"left\", and Neighbours_change allows none such"]], [row.status, row.reasons]
    assert_match(/tries only some values of crew_member's status, without left/, row.notes.fetch(0))
    refute_nil row.run
  end

  def test_a_fixed_value_is_compared_with_the_code
    row = neighbours("Crew_Member_any__one_name")

    assert_equal :open, row.status
    assert_includes row.reasons, "Join leaves a record of crew_member whose name is \"a\", and Neighbours_change allows none such"
    assert_includes row.reasons, "Rename leaves a record of crew_member whose name is \"a\", and Neighbours_change allows none such"
  end

  # A set that uses a constant beside other values can't be compared with the code: TLC never tries "a" here, and Join gives it.
  def test_a_set_that_uses_a_constant_beside_other_values_is_not_compared
    row = neighbours("Crew_Member_any__no_a")

    assert_equal [:open, ["not compared: crew_member's name, since its set uses Crew_Member_name beside other values, and Pinky can't tell which of them the code gives"]], [row.status, row.reasons]
  end

  # Its twin: the export's form, a constant within a limit, is read, and the limit is held against the code's records.
  def test_a_constant_within_a_limit_is_read
    row = neighbours("Crew_Member_any__limited")

    assert_equal [:searched, []], [row.status, row.reasons]
    assert_match(/\ACrew_Member_any allows each of the \d+ records of Member/, row.notes.last)
  end

  # Its twin: narrower than the export, and still every name that the code gives.
  def test_values_written_out_that_the_code_keeps_to_are_searched
    row = neighbours("Crew_Member_any__tried_names")

    assert_equal [:searched, []], [row.status, row.reasons]
    assert_match(/tries only some values of crew_member's name/, row.notes.fetch(0))
  end

  # A rule about the new records that the code doesn't have is named, and compared.
  def test_a_rule_about_new_records_is_named_and_compared
    modules = app(APP)
    connection = TLA::Connection.new(spec("Neighbours_change__active"), modules)
    connection.check(SPECS)

    assert_equal ["Neighbours_change says more of the new records than the rules of their aggregates, at line #{line("Neighbours_change__active") + 4}, and other modules may not keep it"], connection.remarks
    row = neighbours("Neighbours_change__active")

    assert_equal [:open, ["Retire breaks what Neighbours_change says at line #{line("Neighbours_change__active") + 4}"]], [row.status, row.reasons]
  end

  # Its twin: a rule that the code keeps.
  def test_a_rule_about_new_records_that_the_code_keeps_is_searched
    row = neighbours("Neighbours_change__named")

    assert_equal [:searched, []], [row.status, row.reasons]
    assert_match(/says more of the new records than the rules of their aggregates/, row.notes.fetch(0))
  end

  # Rules of the aggregate that say more than the code's narrow the environment too, in the export's own form.
  def test_rules_that_refuse_a_record_of_the_code_are_open
    row = neighbours("Crew_Member_rules__active")

    assert_equal :open, row.status
    assert_match(/\ACrew_Member_rules refuses a Member that the rules of Crew::Member allow: name "\w", status "left"\z/, row.reasons.fetch(0))
  end

  # Its twin: a rule that nobody has written yet is true of every record.
  def test_a_rule_that_nobody_has_written_yet_refuses_no_record
    row = neighbours("Crew_Member_rules__unwritten")

    assert_equal [:searched, []], [row.status, row.reasons]
  end

  # Without the states of a search, nothing is held against the code.
  def test_without_real_calls_the_environment_is_open
    assert_equal [:open, ["its …_rules are held against the records that the code's rules allow, from the states of the app's search, and none were given"]],
                 neighbours(search: false).then { |row| [row.status, row.reasons] }
    row = neighbours("Neighbours_change__one_at_a_time", search: false)

    assert_equal :open, row.status
    assert_match(/it changes one record of crew_member at a time, and one call may change several. Only real calls of the other modules can compare it, and none were given/, row.reasons.fetch(0))
  end

  def test_what_is_outside_the_app_is_not_compared
    row = rows(search: false).fetch("Outside")

    assert_equal :design_only, row.status
    assert_equal ["notice stands for what is outside the app, and Pinky has no concept for it: only TLC checks what Environment says of it (RFC 0016)"], row.reasons
  end

  # A rule that only TLC checks rests on the environment: a narrower one isn't compared there, so the rule isn't established.
  def test_a_rule_that_only_tlc_checks_is_not_established_on_a_narrower_environment
    modules = app(APP)
    found = ->(*cases) { Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Promises.of(spec(*cases), modules, folder: SPECS, solver:) }.find { |row| row.name == "Names_kept" } }
    narrow = found.call("Neighbours_change__one_at_a_time")

    assert_equal :design_only, narrow.status
    assert_match(/it isn't established: TLC checks it with Neighbours_change, which is narrower than what the export writes/, narrow.reasons.last)
    refute_match(/isn't established/, found.call.reasons.join)
  end

  # A rule about several aggregates says which calls it was tried with: here also those of Crew, which has no spec (#477's review).
  def test_a_row_one_step_at_a_time_names_the_calls_of_other_modules
    modules = app(APP)
    across = TLA::Conformance::Across.new(spec, modules, tries(modules))

    assert_equal "of this module and of other modules (4 calls of theirs that write a record of this spec)", across.__send__(:whose, nil)
    assert_equal "of RenameBoth", across.__send__(:whose, Crew::RenameBoth)
  end

  def line(name) = EnvironmentTest.recorded.root.definitions.find { |one| one.name == name }.line
end
