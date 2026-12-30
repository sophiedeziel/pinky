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
      "Shared" => [], "Shared_let" => [:rule], "Deep" => [:rule]
    }

    assert_equal expected, contents.items.to_h { |one| [one.name, one.uses] }
  end

  # What only helps these isn't open: it is looked at with them.
  def test_what_nothing_compares_yet_is_open
    found = contents

    assert_equal %w[Deep Environment Fields Init Issue Operations Pass Pass_1 Shared_let UseRides UseRides_ensures], found.open.select { |one| one.reason == NOT_YET }.map(&:name).sort
    assert_equal ["Rides", 37, "a pass never has fewer than zero rides left"], item(found, "Pass_1").then { |one| [one.unit, one.line, one.meaning] }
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
    %w[Unclear Unclear_named Unclear_constant].each do |name|
      found = item(contents("Unclear", "Unclear_named", "Unclear_constant"), name)

      assert_empty found.uses, name
      assert_equal "Pinky can't tell what it is for: it may be true or false, and nothing in it says which", found.reason, name
    end
    # It can be a rule beside what it does for another one.
    assert_equal [[:of_rule], true], item(contents("Unclear", "Uses_unclear"), "Unclear").then { |one| [one.uses, one.reason.include?("it may be true or false")] }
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

  def test_an_action_that_only_another_action_calls_is_open
    found = contents("Calls_through", instead: { "Issue" => "Calls_through" })

    assert_equal [[:action], NOT_YET], item(found, "UseRides").then { |one| [one.uses, one.reason] }
  end

  def test_the_rules_of_the_requirements_file_are_open
    found = contents(required: %w[Few Falls Fewer])

    assert_equal [["RidesRequirements", [:rule], NOT_YET], ["RidesRequirements", [:step_rule], NOT_YET], ["RidesRequirements", [:of_rule], nil]],
                 %w[Few Falls Fewer].map { |name| item(found, name).then { |one| [one.unit, one.uses, one.reason] } }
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
    found = contents("Hidden", "Hidden_helped", "Uses_hidden", "Hidden_in_let", instead: { "UseRides_allowed" => "Hidden_guard" })

    %w[Hidden Hidden_helped Uses_hidden Hidden_in_let UseRides_allowed UseRides].each do |name|
      assert_match(/\Aa person still has to write NotFollowed: pass\.rb:12 \(Rides\.tla:\d+\)\z/, item(found, name).reason, name)
      assert_equal [["NotFollowed", "pass.rb:12"]], item(found, name).marks.map { |mark| [mark.word, mark.said] }, name
    end
    assert_empty contents.items.flat_map(&:marks)
  end

  def test_a_not_compared_is_named_with_its_reason
    found = item(contents("Compared_not"), "Compared_not")

    assert_equal [["NotCompared", "a list kept in a text"]], found.marks.map { |mark| [mark.word, mark.said] }
    assert_equal [[:rule], NOT_YET], [found.uses, found.reason]
  end

  # The first two have the shape and the name of a part that a flow of another module would use. Pinky doesn't guess that one does.
  def test_what_looks_like_a_part_and_is_used_by_nothing_is_named
    found = contents("Show_allowed", "Show_rides", "Drop", "Left_alone")
    alone = "it says what happens to a variable, and no branch of Operations or Environment calls it"
    unused = "it takes before, pass_id, and no action and no rule uses it"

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
    assert_match(/\APinky can't tell what it is for: it takes before, pass_id, and no action and no rule uses it; a person still has to write NotFollowed: pass\.rb:12/, found.reason)
  end

  def test_what_is_outside_the_app_is_open
    assert_equal [[:outside], "Pinky can't compare what is outside the app"], item(contents("Outside"), "Outside").then { |one| [one.uses, one.reason] }
  end

  # A narrower Spec hides mistakes, since Pinky compares Next (RFC 0016, "Checking a spec").
  def test_a_spec_has_one_form
    %w[Spec_right Spec_listed Spec_alone].each { |name| assert_equal [[:spec]] * 2, uses(with_spec(name, "Fair"), "Spec", name == "Spec_right" ? "Fair" : "Spec"), name }
    wrong = cases("Spec_") - %w[Spec_right Spec_listed Spec_alone]

    assert_equal 7, wrong.size
    wrong.each { |name| assert_no_answer(/\ARides\.tla:\d+: Spec isn't Init/) { with_spec(name) } }
  end

  def test_a_spec_that_uses_another_modules_is_no_answer
    other = TLA::Spec::Instance.new(name: "Passes", of: "Passes", with: {}, line: 9)

    assert_no_answer(/\ARides\.tla:9: it uses Passes, and Pinky can't compare a spec that uses another module's/) do
      contents { |spec| spec.with(modules: spec.modules.merge("Rides" => spec.root.with(instances: [other]))) }
    end
  end

  def test_a_spec_without_one_of_its_four_definitions_is_no_answer
    %w[Init Next Operations Environment].each do |name|
      assert_no_answer(/\ARides\.tla has no #{name}, so/) { contents { |spec| change(spec) { |one| one unless one.name == name } } }
    end
  end
end
