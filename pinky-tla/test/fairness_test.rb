# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# What a spec may assume, and what a rule about a run may say (RFC 0030, #445). A pass has 3 rides and a return trip uses 2, so it
# stops at 1 ride. Fairness on a step that Next doesn't have, or a rule that assumes something of the run, made "every pass is used
# up" hold in TLC. Each case of support/specs/fairness/Fares.tla is read from what SANY gave for it, and has its twin there.
# PnkSpecTest runs the first one through pnk spec, with TLC.
class FairnessTest < Minitest::Test
  include Programs

  FOLDER = File.join(__dir__, "support/specs/fairness")
  LIBRARY = File.join(__dir__, "support/specs/pinky")
  # The first case in Fares.tla. What comes before is a spec without a Spec, and without rules.
  FIRST_CASE = "Fair"
  FAIRNESS = /\AFares\.tla:(\d+): the fairness is about a step that Next may not have, so a false "eventually" could hold\.\nNext: write the step with \/\\ Next, as in WF_vars\(… \/\\ Next\), or use Next, Operations or Environment alone\.\z/
  ASSUMES = "assumes something of the run, so it could hold with nothing checked.\nNext: write it as claims, such as <>(…) or P ~> Q, with only /\\ and \\A around them. " \
            "Fairness in Spec is assumed by every rule: add only the weakest one the app gives, on the one step it needs."

  def self.spec = @spec ||= RecordedJava.spec("#{FOLDER}/Fares.tla", "#{FOLDER}/Fares.xml.gz", [*Dir["#{FOLDER}/*.tla"].sort, "#{LIBRARY}/Pinky.tla"], library: LIBRARY)

  def definitions = FairnessTest.spec.root.definitions
  def line(name) = definitions.find { |one| one.name == name }.line

  # What Contents says of the spec with the case `spec` as its Spec, and these other cases.
  def contents(spec: nil, rules: [])
    right = definitions.take_while { |one| one.name != FIRST_CASE }
    cases = definitions.select { |one| [spec, *rules].include?(one.name) }.map { |one| one.name == spec ? one.with(name: "Spec") : one }
    read = FairnessTest.spec
    TLA::Contents.of(read.with(modules: read.modules.merge("Fares" => read.root.with(definitions: right + cases))), connected: true)
  end

  def refused(**) = assert_raises(TLA::NoAnswer) { contents(**) }.message
  def cases(start) = definitions.map(&:name).select { |name| name.start_with?(start) }

  # Fair_branch is only for Spec_branch_named, and stands outside Spec for the others: that is found after the fairness of Spec.
  HELPERS = ["Fair_branch"].freeze
  TWINS = %w[Spec_one_next Spec_next Spec_operations Spec_named Spec_step Spec_environment].freeze

  # The RFC's Motivation, and each other form that isn't Next, Operations or Environment, or a conjunction with one of them. The
  # message names the line of the WF or SF, in its own module.
  def test_fairness_about_a_step_that_next_may_not_have_is_no_answer
    wrong = cases("Spec_") - TWINS
    assert_equal 10, wrong.size
    wrong.each do |name|
      message = refused(spec: name, rules: HELPERS)
      if name == "Spec_parameter"
        assert_equal "Fares.tla:#{line(name)}: the fairness is about a step that Next may not have, so a false \"eventually\" could hold.\n" \
                     "Next: write Next in the body of Fair_with, as in Fair_with(…) == … /\\ Next: a parameter that stands for Next isn't its name.", message
        next
      end
      assert_match FAIRNESS, message, name
      assert_equal line(name == "Spec_branch_named" ? "Fair_branch" : name), Integer(message[FAIRNESS, 1]), name
    end
  end

  def test_fairness_about_a_step_of_next_is_taken
    TWINS.each { |name| assert_equal [:spec], contents(spec: name, rules: name == "Spec_named" ? ["Fair"] : []).items.find { |one| one.name == "Spec" }.uses, name }
  end

  # RFC 0030: a result names each fairness that Spec assumes, with the \A right around it, also through a definition.
  def test_the_fairness_of_spec_is_each_wf_and_sf_with_its_forall
    listed = ->(spec, rules = []) { contents(spec:, rules:).fairness.map { |one| [one.form, one.line] } }
    assert_equal [[:weak_fairness, line("Spec_one_next")], [:all, line("Spec_one_next")]], listed.("Spec_one_next")
    assert_equal [[:weak_fairness, line("Fair")]], listed.("Spec_named", ["Fair"])
  end

  def test_fairness_outside_spec_is_no_answer
    assert_equal "Fares.tla:#{line("Unused")}: Unused has fairness outside Spec, and fairness stands in Spec only.\n" \
                 "Next: move it to Spec, only if the app gives that step its turn, on the one step that a rule needs, with /\\ Next. Every rule assumes it there.",
                 refused(spec: "Spec_next", rules: ["Unused"])
    # The same fairness, used by Spec.
    assert_equal [:spec], contents(spec: "Spec_named", rules: ["Fair"]).items.find { |one| one.name == "Fair" }.uses
  end

  RULES = %w[Rule_both Rule_step Rule_leads Rule_often Rule_settles Rule_first Rule_wrapped_claim Rule_let_claim Rule_instance_claim].freeze

  # Each passed in TLC, as the RFC says. The check follows a definition with its arguments, a LET and another module's definition.
  def test_a_rule_that_assumes_something_is_no_answer
    wrong = cases("Rule_") - RULES - ["Rule_hidden"]
    assert_equal 14, wrong.size
    wrong.each { |name| assert_equal "Fares.tla:#{line(name)}: #{name} #{ASSUMES}", refused(spec: "Spec_next", rules: [name]), name }
  end

  # chirp on #528: <>(<>P) says the same as <>P, so the way out is to write the formula out. Its twin is Rule_wrapped_claim, whose
  # definition stands around a claim.
  def test_a_claim_named_inside_a_claim_says_to_write_it_out
    assert_equal "Fares.tla:#{line("Rule_hidden")}: Rule_hidden assumes something of the run, so it could hold with nothing checked.\n" \
                 "Next: write out the formula of Hidden in Rule_hidden, so that no claim stands inside another: <>(<>P) says the same as <>P.",
                 refused(spec: "Spec_next", rules: %w[Rule_hidden Hidden])
  end

  def test_a_rule_made_of_claims_is_a_rule_about_a_run
    found = contents(spec: "Spec_next", rules: RULES)
    RULES.each { |name| assert_includes found.items.find { |one| one.name == name }.uses, name == "Rule_step" ? :step_rule : :run_rule, name }
  end
end
