# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# In a spec with half of a flow, fewer texts of other modules are tried: two different ones, or as many as there are ids of a kind.
class ExportFewTextsTest < Minitest::Test
  include Connected

  # Mall::Leave uses a ride and ends a visit, so Desk has half of it. Passes issues passes by itself, each with a holder and a salt.
  ISSUED = {
    "    part Passes::CheckPass\n    part Desk::CheckTill\n" => "    part Passes::UseRide\n",
    "exposes :top_up\n" => "exposes :issue_pass\n",
    "class PassSold < Pinky::Event; end" => "class PassSold < Pinky::Event; field :holder, String; field :salt, String; end",
    "    field :rides, Integer\n    invariant" => "    field :rides, Integer\n    field :holder, String\n    field :salt, String\n    invariant",
    "{ |_event| new(rides: 1) }" => "{ |event| new(rides: 1, holder: event.holder, salt: event.salt) }",
    "def decide(_input) = [PassSold.new]" => "def decide(_input) = [PassSold.new(holder: \"\", salt: \"\")]",
    "  class UseRide < Pinky::Operation" =>
      "  class IssuePass < Pinky::Operation\n    creates Pass\n    emits PassSold\n    input { field :holder, String; field :salt, String }\n" \
      "    def decide(input) = [PassSold.new(holder: input.holder, salt: input.salt)]\n  end\n  class UseRide < Pinky::Operation"
  }.freeze
  EMITS = "    input { field :holder, String; field :salt, String }\n"
  HOLDER = "Passes_IssuePass_holder"
  SALT = "Passes_IssuePass_salt"

  def guard(condition) = { EMITS => "#{EMITS}    requires(\"it is right\", refusal: :wrong, next: \"Ask.\") { |input|\n      #{condition}\n    }\n" }
  def desk(changes = {}, tla: {}, per_kind: 1, app: ISSUED) = exports("Passes::Pass", "Desk::Till", changes: app.merge(changes), edits: { "Passes.tla" => tla }, per_kind:)

  def values(export, name) = export.cfg[/^  #{name} = \{(.*)\}$/, 1].to_s.split(", ").map { |text| text.delete('"') }
  def found(export, rule) = broken(real_java, export, more: "\nAsked == #{rule}\n", rules: ["Asked"], steps: 3)

  # No two passes have one holder. With one text to try, the second pass would always be refused, and a rule about two would never be tried.
  def test_texts_that_have_to_differ
    real_java
    apart = { "IssuePass(pass_id, holder, salt) ==" => "IssuePass(pass_id, holder, salt) == (\\A other \\in DOMAIN pass : pass[other].holder # holder) /\\" }
    unique = "\\A one \\in DOMAIN passes_pass : \\A other \\in DOMAIN passes_pass : (one # other /\\ passes_pass[one].holder # \"\") => passes_pass[one].holder # passes_pass[other].holder"
    two = "\\A one \\in DOMAIN passes_pass : \\A other \\in DOMAIN passes_pass : (passes_pass[one].holder # \"\" /\\ passes_pass[other].holder # \"\") => one = other"
    right = desk(tla: apart, per_kind: 2)

    assert_equal %w[a b], values(right, HOLDER)
    assert_nil found(right, unique)
    assert_equal :invariant, found(right, two), "two passes with a holder are there"
    assert_equal :invariant, found(desk(tla: { "IssuePass(pass_id, holder, salt) ==" => "IssuePass(pass_id, holder, salt) == (\\A other \\in DOMAIN pass : pass[other].holder = pass[other].holder) /\\" }, per_kind: 2), unique)
  end

  def test_texts_that_have_to_be_equal
    real_java
    same = "\\A one \\in DOMAIN passes_pass : passes_pass[one].holder = passes_pass[one].salt"
    issued = "\\A one \\in DOMAIN passes_pass : passes_pass[one].holder = \"\""
    right = desk(guard("input.holder == input.salt"))

    assert_equal [%w[a b], %w[a b]], [values(right, HOLDER), values(right, SALT)]
    assert_nil found(right, same)
    assert_equal :invariant, found(right, issued), "the call runs"
    # The mistake is in the event now, so only two different texts show it.
    assert_equal :invariant, found(desk({ **guard("input.holder != input.salt") }), same)
  end

  # Nothing in this spec asks about the salt, and it has two all the same. The .cfg names what is left out.
  def test_every_text_has_two
    real_java
    plain = desk

    assert_equal [%w[a b], %w[a b]], [values(plain, HOLDER), values(plain, SALT)]
    assert_match(/^\\\* Only half of a flow is here, so fewer texts .*:\n(?:\\\*   .*\n)*?\\\*   #{SALT}: ""$/, plain.cfg)
    assert(plain.untried.any? { |line| line.start_with?("Only half of a flow is here") }, "the command says it too")
    assert_equal %w[a b c], values(desk(per_kind: 3), SALT), "as many as there are ids of a kind"
  end

  # A text that the other spec writes out stays, also when it is neither the shortest nor the longest.
  def test_a_text_that_is_written_out_stays
    real_java
    named = values(desk(guard("input.holder != \"main\" && input.holder != \"the longest\"")), HOLDER)

    assert_includes named, "main"
    assert_includes named, "the longest"
    refute_includes [named.min_by(&:length), named.max_by(&:length)], "main"
  end

  # Only the half of Leave leaves the holder open, and it can be empty then. Desk::Ride can't be called here.
  def test_a_text_that_only_a_half_leaves_open_can_be_empty
    real_java
    open = desk({
      "exposes :sell, :ride\n" => "exposes :sell\n", "class RideUsed < Pinky::Event; end" => "class RideUsed < Pinky::Event; field :holder, String; end",
      "{ |pass, _event| pass.with(rides: pass.rides - 1) }" => "{ |pass, event| pass.with(rides: pass.rides - 1, holder: event.holder) }",
      "def decide(_pass, _input) = [RideUsed.new]" => "def decide(pass, _input) = [RideUsed.new(holder: pass.holder.strip)]"
    })

    assert_match(/any_holder \\in Passes!UseRide_any_holder/, open.tla[/^Mall_Leave.*?(?=\n\n)/m])
    assert_includes values(open, "Passes_Pass_holder"), ""
    assert_operator values(open, "Passes_Pass_holder").size, :>=, 2
  end

  # Without a half, the values of the other .cfg stay as they are.
  def test_a_spec_with_no_half_keeps_its_texts
    real_java
    whole = desk(app: ISSUED.reject { |right, _| right.include?("part Desk::CheckTill") })

    assert_equal ["", "a", "b"], values(whole, SALT).sort
    refute_match(/fewer texts/, whole.cfg)
  end
end
