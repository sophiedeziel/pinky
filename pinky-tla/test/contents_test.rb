# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/catalogue"

# What each definition of a spec is for. Nothing in a spec may be left out in silence: a rule written ~\E, one inside another
# definition, one in the requirements file and a NotFollowed that nothing evaluates each passed for a right spec in a trial of
# #181. Each mistake here has a twin that is right.
class ContentsTest < Minitest::Test
  include Catalogue

  NOT_YET = "it isn't compared with the code yet"

  def test_each_definition_of_a_right_spec_has_its_uses
    expected = {
      "Positive" => [:of_assumption], "vars" => [:variables], "PassIds_given" => [:part], "Most" => %i[part of_rule], "Init" => [:start], "Pass" => %i[records of_rule],
      "UseRides_allowed" => [:part], "UseRides_after" => [:part], "UseRides_ensures" => [:postcondition], "Issue" => [:action], "UseRides" => [:action],
      "Operations" => [:operations], "Environment" => [:environment], "Next" => [:next], "Within_steps" => [:bound], "Fields" => [:rule], "Pass_1" => [:rule],
      "Shared" => [], "Counts" => [:value], "Even" => [:of_assumption], "Shared_let" => [:rule], "Deep" => [:rule]
    }

    assert_equal expected, contents.items.to_h { |one| [one.name, one.uses] }
  end

  # What only helps these isn't open: it is looked at with them.
  def test_what_nothing_compares_yet_is_open
    found = contents

    assert_equal %w[Deep Environment Fields Init Issue Operations Pass Pass_1 Shared_let UseRides UseRides_ensures], found.open.select { |one| one.reason == NOT_YET }.map(&:name).sort
    assert_equal ["Rides", 40, "a pass never has fewer than zero rides left"], item(found, "Pass_1").then { |one| [one.unit, one.line, one.meaning] }
  end

  def test_a_rule_is_open_however_it_is_written
    { "Rule_" => :rule, "Step_" => :step_rule, "Run_" => :run_rule }.each do |start, use|
      names = cases(start)
      assert_operator names.size, :>, 1
      found = contents(*names, "alone")

      names.each do |name|
        assert_includes item(found, name).uses, use, name
        refute_nil item(found, name).reason, name
      end
    end
    assert_equal "only TLC checks it, since it is about a whole run", item(contents("Run_ends"), "Run_ends").reason
  end

  def test_a_value_is_no_rule_and_is_not_open
    names = cases("Value_")
    found = contents(*names)

    (names - %w[Value_not_followed Value_tried_not_followed]).each { |name| assert_equal [[:value], nil], [item(found, name).uses, item(found, name).reason], name }
    # The second one is what the export writes for a text that it can't follow. An ASSUME says that it is a set.
    %w[Value_not_followed Value_tried_not_followed].each do |name|
      assert_equal [[:value], true], item(found, name).then { |one| [one.uses, one.reason.start_with?("a person still has to write NotFollowed: a.rb:1")] }, name
    end
  end

  # One variable is a list of them only where TLA+ takes a list. By itself it could be true or false.
  def test_one_variable_is_a_list_only_where_it_is_used_as_one
    assert_equal [%i[variables of_rule], nil], item(contents("alone", "Step_one_variable"), "alone").then { |one| [one.uses, one.reason] }
    assert_match(/it may be true or false/, item(contents("alone"), "alone").reason)
  end

  def test_what_may_be_true_or_false_is_open_and_never_taken_for_a_value
    names = %w[Unclear Unclear_named Unclear_constant Unclear_flag Unclear_if Unclear_case]
    names.each do |name|
      found = item(contents(*names), name)

      assert_empty found.uses, name
      assert_equal "Pinky can't tell what it is for: it may be true or false, and nothing in it says which", found.reason, name
    end
    # It can be a rule beside what it does for another one.
    assert_equal [[:of_rule], true], item(contents("Unclear", "Uses_unclear"), "Unclear").then { |one| [one.uses, one.reason.include?("it may be true or false")] }
  end

  # The same where TLA+ takes a list in UNCHANGED or in fairness.
  def test_one_variable_is_a_list_in_unchanged_and_in_fairness
    %w[Keeps_alone Fair_alone].each { |name| assert_includes item(contents("alone", name), "alone").uses, :variables, name }
  end

  def test_a_rule_that_a_guard_also_asks_has_both_uses
    found = item(contents(instead: { "UseRides_allowed" => "Asks_a_rule" }), "Pass_1")

    assert_equal [%i[part rule], "#{NOT_YET}. An action uses it too"], [found.uses, found.reason]
    assert_equal [[:rule], NOT_YET], item(contents, "Pass_1").then { |one| [one.uses, one.reason] }
  end

  def test_a_rule_that_only_another_rule_reaches_has_both_uses
    found = contents("Inner", "Middle", "Outer", "Help", "Helped")

    assert_equal [%i[rule of_rule], %i[rule of_rule], [:rule], [:of_rule], [:rule]], uses(found, "Inner", "Middle", "Outer", "Help", "Helped")
    assert_equal [NOT_YET, NOT_YET, NOT_YET, nil, NOT_YET], %w[Inner Middle Outer Help Helped].map { |name| item(found, name).reason }
  end

  # Joined to the action, it takes the faulty step away (RFC 0016, "Exporting a slice").
  def test_a_postcondition_that_an_action_asks_has_both_uses
    assert_equal %i[part postcondition], item(contents(instead: { "UseRides" => "Asks_a_postcondition" }), "UseRides_ensures").uses
    assert_equal [:postcondition], item(contents, "UseRides_ensures").uses
    # Also when nothing in it says that it is true or false.
    unclear = contents(instead: { "UseRides" => "Asks_a_postcondition", "UseRides_ensures" => "Unclear_ensures" })
    assert_equal [%i[part postcondition], NOT_YET], item(unclear, "UseRides_ensures").then { |one| [one.uses, one.reason] }
  end

  # What Environment calls is compared too.
  def test_an_action_of_the_environment_is_one
    assert_equal [[:action], NOT_YET], item(contents("Drop", instead: { "Environment" => "Environment_drops" }), "Drop").then { |one| [one.uses, one.reason] }
    assert_empty item(contents("Drop"), "Drop").uses
  end

  # Init and a postcondition are looked at with what they use.
  def test_what_init_or_a_postcondition_uses_has_that_use
    { "Init" => %w[Init_named Starts], "UseRides_ensures" => %w[Named_ensures Exactly] }.each do |place, (named, helper)|
      assert_equal [[:of_rule], nil], item(contents(helper, instead: { place => named }), helper).then { |one| [one.uses, one.reason] }, helper
      assert_empty item(contents(helper), helper).uses, helper
    end
  end

  # It says what happens, and a postcondition says what is true after.
  def test_an_action_is_no_postcondition_whatever_its_name
    assert_equal [[], true], item(contents("Moves_ensures"), "Moves_ensures").then { |one| [one.uses, one.reason.include?("no branch of Operations or Environment calls it")] }
  end

  def test_an_action_that_only_another_action_calls_is_open
    found = contents("Calls_through", instead: { "Issue" => "Calls_through" })

    assert_equal [[:action], NOT_YET], item(found, "UseRides").then { |one| [one.uses, one.reason] }
  end

  def test_the_rules_of_the_requirements_file_are_open
    found = contents(required: %w[Few Falls Fewer])

    assert_equal [["RidesRequirements", [:rule], NOT_YET], ["RidesRequirements", [:step_rule], NOT_YET], ["RidesRequirements", [:of_rule], nil]],
                 %w[Few Falls Fewer].map { |name| item(found, name).then { |one| [one.unit, one.uses, one.reason] } }
  end

  # Also when a rule there names it: then a branch of Rides does what the requirements say.
  def test_an_action_of_the_requirements_that_a_branch_calls_is_no_answer
    assert_equal [:step_rule], item(contents(required: %w[Few Take Takes]), "Takes").uses
    assert_no_answer(/\ARidesRequirements\.tla:\d+: Take says what happens to a variable/) { contents(instead: { "Environment" => "Environment_takes" }, required: %w[Few Take Takes]) }
  end

  # printfarm's, on #324: with a Spec, which says Next of every step, each of these was open.
  def test_an_action_of_the_requirements_that_only_next_calls_is_no_answer
    assert_no_answer(/\ARidesRequirements\.tla:\d+: Take says what happens to a variable/) { contents("Spec_right", "Fair", instead: { "Next" => "Next_takes" }, required: %w[Few Take]) { |spec| as_spec(spec, "Spec_right") } }
    assert_no_answer(/\ARidesRequirements\.tla:\d+: Environment says what happens to a variable/) do
      contents("Spec_right", "Fair", required: %w[Few Take]) do |spec|
        from_requirements(as_spec(spec, "Spec_right"), "Take", "Environment", instances: spec.root.instances.map { |one| TLA::Spec::Instance.new(name: nil, of: one.of, with: one.with, line: one.line) })
      end
    end
    # A rule about each step still can name one, with a Spec too.
    assert_equal [:step_rule], item(contents("Spec_right", "Fair", required: %w[Few Take Takes]) { |spec| as_spec(spec, "Spec_right") }, "Takes").uses
  end

  # ReaderTest has the file itself. Its twin is the test above.
  def test_a_requirements_file_that_is_left_out_is_no_answer
    assert_no_answer(/\ARides\.tla doesn't use RidesRequirements\.tla, which is beside it, so nothing reads the rules there\.\nNext: write INSTANCE RidesRequirements in Rides\.tla/) do
      contents { |spec| spec.with(left_out: ["Rides"]) }
    end
  end

  # `Fewer`, above, is the twin: it has a primed variable, and says what a step may do.
  def test_an_action_in_the_requirements_is_no_answer
    %w[Take Keep Take_one].each do |name|
      assert_no_answer(/\ARidesRequirements\.tla:\d+: #{name} says what happens to a variable, and the requirements never say how\.$/) { contents(required: ["Few", name]) }
    end
  end

  def test_what_it_extends_is_read_also_through_another_module
    found = contents("Shares", "Inner")

    assert_equal [["RidesShared", [:of_rule]], ["RidesDeepest", [:rule]]], %w[Shared Deep].map { |name| item(found, name).then { |one| [one.unit, one.uses] } }
    # RidesShared has a LET with this name.
    assert_equal [:rule], item(found, "Inner").uses
  end

  def test_a_not_followed_is_found_where_no_evaluation_gets_to_it
    found = contents("Hidden", "Hidden_helped", "Uses_hidden", "Hidden_in_let", "Hidden_in_steps", "Hidden_in_fairness", instead: { "UseRides_allowed" => "Hidden_guard" })

    %w[Hidden Hidden_helped Uses_hidden Hidden_in_let Hidden_in_steps Hidden_in_fairness UseRides_allowed UseRides].each do |name|
      assert_match(/\Aa person still has to write NotFollowed: pass\.rb:12 \(Rides\.tla:\d+\)\z/, item(found, name).reason, name)
      assert_equal [["NotFollowed", "pass.rb:12"]], item(found, name).marks.map { |mark| [mark.word, mark.said] }, name
    end
    assert_empty contents.items.flat_map(&:marks)
  end

  # The one of the requirements is two lines below the start of its definition, and is reached from another module.
  def test_each_mark_is_named_with_its_own_place
    found = item(contents("Uses_needed", required: ["Needed"]), "Uses_needed")
    line = Catalogue.spec.modules["RidesRequirements"].definitions.find { |one| one.name == "Needed" }.line

    assert_equal "a person still has to write NotFollowed: needs.rb:1 (Rides.tla:#{found.line}), NotFollowed: needs.rb:2 (RidesRequirements.tla:#{line + 2})", found.reason
  end

  def test_a_not_compared_is_named_with_its_reason
    found = item(contents("Compared_not"), "Compared_not")

    assert_equal [["NotCompared", "a list kept in a text"]], found.marks.map { |mark| [mark.word, mark.said] }
    assert_equal [[:rule], NOT_YET], [found.uses, found.reason]
  end

  # No definition has it. An ASSUME with nothing to say is in no item.
  def test_a_mark_in_an_assume_is_named
    found = contents("Assumed_hidden", "Assumed_apart")

    assert_equal [[:assumption], "a person still has to write NotFollowed: pass.rb:12 (Rides.tla:#{item(found, "Assumed_hidden").line})"], item(found, "Assumed_hidden").then { |one| [one.uses, one.reason] }
    assert_equal [["NotCompared"], nil], item(found, "Assumed_apart").then { |one| [one.marks.map(&:word), one.reason] }
    assert_equal 2, found.items.count { |one| one.uses == [:assumption] }
    assert_empty contents.items.select { |one| one.uses == [:assumption] }
    through = item(contents("Not_said", "Assumed_through"), "Assumed_through")
    assert_equal [[:assumption], ["pass.rb:12"]], [through.uses, through.marks.map(&:said)], "in what it calls"
    there = contents(required: %w[Few]) do |spec|
      hidden = Catalogue.spec.root.assumptions.select { |one| one.name == "Assumed_hidden" }
      spec.with(modules: spec.modules.merge("RidesRequirements" => spec.modules["RidesRequirements"].with(assumptions: hidden)))
    end
    assert_equal ["RidesRequirements"], there.items.select { |one| one.uses == [:assumption] }.map(&:unit)
    unnamed = contents("Assumed_hidden") { |spec| spec.with(modules: spec.modules.merge("Rides" => spec.root.with(assumptions: spec.root.assumptions.map { |one| one.with(name: nil) }))) }
    assert_equal "ASSUME", unnamed.items.find { |one| one.uses == [:assumption] }.name
  end

  # The ASSUME of Rides is about its own constant. What the requirements are given can be something else.
  def test_a_constant_of_the_requirements_is_what_it_is_given
    expression = ->(form, value, *parts) { TLA::Spec::Expression.new(form:, value:, parts:, definitions: [], line: 9) }
    one = expression.call(:number, 1)
    known = [[:value], nil]

    assert_equal known, item(contents(required: %w[Few Given]), "Given").then { |found| [found.uses, found.reason] }
    assert_equal known, given(expression.call(:set, nil, one))
    ["Issue_rides", "Flag"].each { |name| assert_equal [[], "Pinky can't tell what it is for: it may be true or false, and nothing in it says which"], given(expression.call(:constant, name)), name }
    [expression.call(:operator, "TRUE"), expression.call(:operator, "=", one, one)].each { |value| assert_match(/it may be true or false/, given(value).last) }
  end

  # Used twice, and only one of them is given a set.
  def test_a_constant_that_is_given_twice_has_to_be_a_set_each_time
    set, flag = [[:set, nil], [:constant, "Flag"]].map { |form, value| TLA::Spec::Expression.new(form:, value:, parts: [], definitions: [], line: 9) }

    assert_equal [[:value], nil], given(set, set)
    [[set, flag], [flag, set]].each { |values| assert_match(/it may be true or false/, given(*values).last) }
  end

  # The use of Given and why it is open, when the requirements are given these for UseRides_rides, each in an INSTANCE of its own.
  def given(*values)
    found = contents(required: %w[Few Given]) do |spec|
      used = spec.root.instances.fetch(0)
      instances = values.each_with_index.map { |value, at| TLA::Spec::Instance.new(name: "#{used.name}#{at if at.positive?}", of: used.of, with: used.with.merge("UseRides_rides" => value), line: used.line) }
      spec.with(modules: spec.modules.merge("Rides" => spec.root.with(instances:)))
    end
    item(found, "Given").then { |item| [item.uses, item.reason] }
  end

  def test_only_a_limit_on_the_steps_is_a_bound
    assert_equal [[:rule], NOT_YET], item(contents("Not_a_bound"), "Not_a_bound").then { |one| [one.uses, one.reason] }
    assert_equal [[:bound], nil], item(contents, "Within_steps").then { |one| [one.uses, one.reason] }
  end

  # The first two have the shape and the name of a part that a flow of another module would use. Pinky doesn't guess that one does.
  def test_what_looks_like_a_part_and_is_used_by_nothing_is_named
    found = contents("Show_allowed", "Show_rides", "Drop", "Left_alone")
    alone = "it says what happens to a variable, and no branch of Operations or Environment calls it"
    unused = "it takes before, pass_id, and no action and no rule uses it. A flow that this spec doesn't have may use it"

    { "Show_allowed" => unused, "Show_rides" => unused, "Drop" => alone, "Left_alone" => alone }.each do |name, why|
      assert_equal [[], "Pinky can't tell what it is for: #{why}"], item(found, name).then { |one| [one.uses, one.reason] }, name
      assert_equal Catalogue.spec.root.definitions.find { |one| one.name == name }.line, item(found, name).line
    end
    assert_equal [[:part], nil], item(found, "UseRides_allowed").then { |one| [one.uses, one.reason] }
  end

  # As in chirp's Accounts: neither reason may hide the other one.
  def test_what_nothing_uses_and_is_not_followed_says_both
    found = item(contents("Show_hidden"), "Show_hidden")

    assert_empty found.uses
    assert_match(/\APinky can't tell what it is for: it takes before, pass_id, and no action and no rule uses it\. A flow that this spec doesn't have may use it; a person still has to write NotFollowed: pass\.rb:12/, found.reason)
  end

  def test_what_is_outside_the_app_is_open
    assert_equal [[:outside], "Pinky can't compare what is outside the app"], item(contents("Outside"), "Outside").then { |one| [one.uses, one.reason] }
  end

  # A narrower Spec hides mistakes, since Pinky compares Next (RFC 0016, "Checking a spec").
  def test_a_spec_has_one_form
    %w[Spec_right Spec_listed Spec_alone].each { |name| assert_equal [[:spec]] * 2, uses(with_spec(name, "Fair"), "Spec", name == "Spec_right" ? "Fair" : "Spec"), name }
    # Fairness for each record is fairness.
    assert_equal [:spec], item(with_spec("Spec_fair_each"), "Spec").uses
    found = with_spec("Spec_fair_named", "Fair_each", "Fair_unused")
    assert_equal [[:spec], [:spec]], uses(found, "Spec", "Fair_each")
    assert_equal [[:run_rule], "only TLC checks it, since it is about a whole run"], item(found, "Fair_unused").then { |one| [one.uses, one.reason] }, "Spec doesn't use it"
    wrong = cases("Spec_") - %w[Spec_right Spec_listed Spec_alone Spec_fair_each Spec_fair_named]

    assert_equal 10, wrong.size
    wrong.each { |name| assert_no_answer(/\ARides\.tla:\d+: Spec isn't Init/) { with_spec(name) } }
  end

  # printfarm's, on #324: only a set that was the whole definition was seen.
  def test_a_set_of_records_is_open_wherever_it_is_written
    names = cases("Set_")
    found = contents(*names, "Asks_a_set", "Uses_sets")

    (names - %w[Set_named Set_record]).each { |name| assert_equal [%i[records of_rule], NOT_YET], [item(found, name).uses, item(found, name).reason], name }
    assert_equal [:rule], item(found, "Asks_a_set").uses, "a rule that has a set in it is no set"
    # Another name for a set, which is open itself, and a record.
    assert_equal [[:of_rule], nil], item(found, "Set_named").then { |one| [one.uses, one.reason] }
    assert_equal [[:of_rule], nil], item(found, "Set_record").then { |one| [one.uses, one.reason] }
  end

  # The same: it had a use, so nothing said that no branch calls it.
  def test_an_action_that_only_a_rule_names_is_open
    found = contents(*cases("Refill"), "Never_more", "Moves_refill", "Moves_fall")
    why = "Pinky can't tell what it is for: it says what happens to a variable, and no branch of Operations or Environment calls it"

    assert_equal 4, cases("Refill").size
    cases("Refill").each { |name| assert_equal [[:of_rule], why], [item(found, name).uses, item(found, name).reason], name }
    assert_equal [[:of_rule], nil], item(found, "Never_more").then { |one| [one.uses, one.reason] }
    assert_equal [%i[action of_rule], NOT_YET], item(found, "UseRides").then { |one| [one.uses, one.reason] }
  end

  def test_a_mark_after_with_is_named
    mark = item(contents("Hidden"), "Hidden").marks.first
    body = Catalogue.spec.root.definitions.find { |one| one.name == "Hidden" }.body
    found = contents(required: %w[Few]) do |spec|
      instances = spec.root.instances.map { |used| TLA::Spec::Instance.new(name: used.name, of: used.of, with: used.with.merge("UseRides_rides" => body), line: used.line) }
      spec.with(modules: spec.modules.merge("Rides" => spec.root.with(instances:)))
    end

    assert_equal [[:given], [mark], "a person still has to write #{mark}"], item(found, "Needs").then { |one| [one.uses, one.marks, one.reason] }
    assert_empty contents(required: %w[Few]).items.select { |one| one.uses == [:given] }
  end

  # printfarm's, on #324: a name in the requirements was looked for in Rides, where it was something else.
  def test_a_name_means_what_it_does_in_its_own_module
    own = %w[Calm Steady Every Quiet]
    ["Assumes_a_rule", "Assumes_a_let", "Assumes_no_variable", "Assumes_a_list_from_there"].each do |name|
      assert_no_answer(/\ARides\.tla:\d+: Spec isn't Init/) { with_spec(name, *own, required: %w[Few Calm Every Calm_named Every_named All_named Calm_let]) }
    end
    assert_equal [:spec], item(with_spec("Assumes_its_own", *own, required: %w[Few Calm]), "Spec").uses
  end

  # What Spec says is taken for granted, and nobody checks it.
  def test_a_requirement_that_spec_takes_for_granted_is_open
    %w[Assumes_fairness_there Assumes_it_by_a_name].each do |name|
      found = with_spec(name, "Steady", "Fair_there", required: %w[Few Steady Steady_named])
      there = found.items.select { |one| one.unit == "RidesRequirements" && one.name.start_with?("Steady") }

      assert_equal [%i[spec run_rule]] * 2, there.map { |one| one.uses.first(2) }, name
      there.each { |one| assert_match(/\ASpec takes it for granted, so nothing checks it: write what Spec assumes in Rides\.tla/, one.reason, name) }
      assert_nil item(found, "Spec").reason
    end
    # Rides says what it assumes itself, and a requirement that Spec doesn't use is only for TLC.
    found = with_spec("Assumes_its_own", "Calm", required: %w[Few Steady])
    assert_equal [[:spec], nil], item(found, "Calm").then { |one| [one.uses, one.reason] }
    assert_equal [[:run_rule], "only TLC checks it, since it is about a whole run"], item(found, "Steady").then { |one| [one.uses, one.reason] }
  end

  # printfarm's, on #324: the requirements can also come in through EXTENDS, and so can what they extend.
  def test_a_requirement_that_spec_takes_for_granted_is_open_through_extends
    extended = lambda do |through, taken|
      contents("Assumes_its_own", "Calm", required: %w[Few Steady]) do |spec|
        spec = as_spec(spec, "Assumes_its_own")
        spec = from_requirements(spec, "Steady", "Calm", instances: []) if taken
        spec.with(modules: spec.modules.merge("Rides" => spec.root.with(instances: [], extends: spec.root.extends + [through])))
      end
    end

    there = item(extended.call("RidesRequirements", true), "Calm")
    assert_equal ["RidesRequirements", %i[spec run_rule]], [there.unit, there.uses]
    assert_match(/\ASpec takes it for granted, so nothing checks it/, there.reason)
    ours = extended.call("RidesRequirements", false).items.find { |one| one.unit == "Rides" && one.name == "Calm" }
    assert_equal [[:spec], nil], [ours.uses, ours.reason]

    # RidesShared, which Rides extends, can bring them in, and what it says itself is the spec's own.
    shared = lambda do |spec, extends: [], definitions: []|
      file = spec.modules["RidesShared"]
      spec.with(modules: spec.modules.merge("Rides" => spec.root.with(instances: []), "RidesShared" => file.with(extends: file.extends + extends, definitions: file.definitions + definitions)))
    end
    found = contents("Assumes_its_own", "Calm", required: %w[Few Steady]) do |spec|
      shared.call(from_requirements(as_spec(spec, "Assumes_its_own"), "Steady", "Calm", instances: []), extends: ["RidesRequirements"])
    end
    assert_equal ["RidesRequirements", %i[spec run_rule]], item(found, "Calm").then { |one| [one.unit, one.uses] }
    found = contents("Assumes_its_own", "Calm") do |spec|
      calm = Catalogue.spec.modules["RidesRequirements"].definitions.find { |one| one.name == "Steady" }.with(name: "Calm")
      shared.call(change(as_spec(spec, "Assumes_its_own")) { |one| one unless one.name == "Calm" }, definitions: [calm])
    end
    assert_equal ["RidesShared", [:spec], nil], item(found, "Calm").then { |one| [one.unit, one.uses, one.reason] }
  end

  # Only the Outside of Rides says what is outside the app.
  def test_an_outside_in_the_requirements_is_like_any_other
    assert_match(/it may be true or false/, item(contents(required: %w[Few Outside]), "Outside").reason)
    assert_equal [:outside], item(contents("Outside"), "Outside").uses
  end

  def test_a_spec_that_uses_another_modules_is_no_answer
    other = TLA::Spec::Instance.new(name: "Passes", of: "Passes", with: {}, line: 9)

    assert_no_answer(/\ARides\.tla:9: it uses Passes, and Pinky can't compare a spec that uses another module's/) do
      contents { |spec| spec.with(modules: spec.modules.merge("Rides" => spec.root.with(instances: [other]))) }
    end
  end

  def test_a_spec_whose_requirements_use_another_modules_is_no_answer
    other = TLA::Spec::Instance.new(name: "Passes", of: "Passes", with: {}, line: 9)

    assert_no_answer(/\ARidesRequirements\.tla:9: it uses Passes/) do
      contents(required: %w[Few]) { |spec| spec.with(modules: spec.modules.merge("RidesRequirements" => spec.modules["RidesRequirements"].with(instances: [other]))) }
    end
  end

  # All the variables, also those that EXTENDS brings in: a step that changes only the others would pass for none.
  def test_a_spec_lists_the_variables_of_what_it_extends
    more = ->(spec) { spec.with(modules: spec.modules.merge("RidesShared" => spec.modules["RidesShared"].with(variables: { "other" => 2 }))) }

    assert_equal [:spec], item(with_spec("Spec_right", "Fair"), "Spec").uses
    assert_no_answer(/\ARides\.tla:\d+: Spec isn't Init/) { contents("Spec_right", "Fair") { |spec| more.call(change(spec) { |one| one.name == "Spec_right" ? one.with(name: "Spec") : one }) } }
  end

  def test_a_spec_without_one_of_its_four_definitions_is_no_answer
    %w[Init Next Operations Environment].each do |name|
      assert_no_answer(/\ARides\.tla has no #{name}, so/) { contents { |spec| change(spec) { |one| one unless one.name == name } } }
    end
  end
end
