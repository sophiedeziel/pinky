# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# In a spec with half of a flow, fewer texts of other modules are tried. Two different ones stay wherever a text is asked about, and one is
# enough only for a text that nothing asks about.
class ExportFewTextsTest < Minitest::Test
  include Connected

  # Mall::Leave uses a ride and ends a visit, so Desk has half of it. Passes issues passes by itself, each with a holder and a salt.
  ISSUED = {
    "    part Passes::CheckPass\n    part Desk::CheckTill\n" => "    part Passes::UseRide\n",
    "exposes :top_up\n" => "exposes :issue_pass\n  def self.right?(input) = [input.salt].max_by(&:hash) != input.holder\n  def self.fine?(holder) = [holder].max_by(&:hash) == holder\n  def self.kept = (@kept ||= [])\n  def self.known?(holder) = [holder].max_by(&:hash) != kept.last\n",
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
  ALONE = "One text each, since nothing in this spec asks about it"

  def guard(condition) = { EMITS => "#{EMITS}    requires(\"it is right\", refusal: :wrong, next: \"Ask.\") { |input|\n      #{condition}\n    }\n" }
  def desk(changes = {}, tla: {}, per_kind: 1, app: ISSUED) = exports("Passes::Pass", "Desk::Till", changes: app.merge(changes), edits: { "Passes.tla" => tla }, per_kind:)
  # A guard's block is read from its file, so here the app has files.
  def app(source, changes = {})
    super.tap do
      changed = changes.reduce(source) { |text, (right, wrong)| text.sub(right) { wrong } }
      changed.scan(/^module .*?^end$/m) { |text| write("app/#{text[/\w+$/].downcase}.rb", text) }
    end
  end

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

  def test_one_text_only_where_nothing_asks
    real_java
    plain = desk

    assert_equal %w[a], values(plain, SALT)
    assert_match(/^\\\* #{ALONE}, and no guard or rule that isn't followed is given it\. .*:\n(?:\\\*   .*\n)*?\\\*   #{SALT}: only "a"$/, plain.cfg)
    assert(plain.untried.any? { |line| line.start_with?(ALONE) }, "the command says it too")
    # Nobody can follow these two. One is given the whole input, so it may read the salt, and does. The other is given the holder alone.
    whole = desk(guard("Passes.right?(input)"))

    assert_match(/IssuePass(?:.*\n)*?.*NotFollowed/, File.read(path("spec/Passes.tla")))
    assert_equal [%w[a b], %w[a b]], [values(whole, HOLDER), values(whole, SALT)]
    refute_match(/#{ALONE}/, whole.cfg)
    alone = desk(guard("Passes.fine?(input.holder)"))

    assert_equal [%w[a b], %w[a]], [values(alone, HOLDER), values(alone, SALT)]
    # This helper compares the holder with a salt that the app kept somewhere else. That isn't seen, so the salt has one text here, and
    # the .cfg names it, so that a person can give it more.
    elsewhere = desk(guard("Passes.known?(input.holder)"))

    assert_equal [%w[a b], %w[a]], [values(elsewhere, HOLDER), values(elsewhere, SALT)]
    assert_match(/^\\\*   #{SALT}: only "a"$/, elsewhere.cfg)
    # A block that nobody can tell it of leaves two for every text.
    unsure = desk(guard("Passes.fine?(input.holder) && [1].all? { |one, two = 1| two }"))

    assert_equal [%w[a b], %w[a b]], [values(unsure, HOLDER), values(unsure, SALT)]
  end

  # A person writes the guard that wasn't followed, and it asks about the salt.
  def test_a_guard_that_is_written_later
    real_java
    before = desk(guard("Passes.fine?(input.holder)"))
    after = desk(guard("Passes.fine?(input.holder)"), tla: { /NotFollowed\("[^"]*", TRUE\)/ => "salt # holder" })

    assert_equal [%w[a], %w[a b]], [values(before, SALT), values(after, SALT)]
  end

  # Without a half, the values of the other .cfg stay as they are.
  def test_a_spec_with_no_half_keeps_its_texts
    real_java
    whole = desk(app: ISSUED.reject { |right, _| right.include?("part Desk::CheckTill") })

    assert_equal ["", "a", "b"], values(whole, SALT).sort
    refute_match(/fewer texts|#{ALONE}/, whole.cfg)
  end
end
