# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/proof"
require_relative "support/claims"

# A rule that breaks only for a text other than the first one the prover makes for a path (#196). Each has a twin that
# no text breaks, which is never proved by mistake.
class ProofOfManyTextsTest < Minitest::Test
  include Claims

  SPACES = ["\t", "\n", "\v", "\f", "\r", " "].freeze
  WIDE = ["\u0085", "\u00A0", "\u1680", *"\u2000".."\u200A", "\u2028", "\u2029", "\u202F", "\u205F", "\u3000"].freeze
  BLANK = /\A[[:space:]]*\z/

  # A note that stores any text, with this rule.
  def self.notes(&rule)
    Module.new do
      extend Pinky::Module
      exposes :write
      written = const_set(:Written, Class.new(Pinky::Event) { field :text, String })
      note = const_set(:Note, Class.new(Pinky::Aggregate) {
        field :text, String
        invariant("the rule", &rule)
        evolve { creates(written) { |e| new(text: e.text) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) {
        creates note
        emits written
        input { field :text, String }
        define_method(:decide) { |input| [written.new(text: input.text)] }
      })
    end
  end

  def counterexample(mod)
    claim = claim(mod, "the rule")
    finding = findings(claim).find { |one| one.kind == :counterexample }

    refute_nil finding, "no counterexample: #{gaps(claim).map(&:reason).inspect}"
    assert_equal :violation, finding.run.replay.last.verdict
    finding.input.values.first
  end

  # Every one of these texts is listed, so no text gets past the rule: it must not read proved.
  def assert_not_proved_for_lack_of_texts(mod)
    claim = claim(mod, "the rule")

    refute claim.proved?
    assert_empty findings(claim)
    assert_match(/so many known ones .* there may be none/, gaps(claim).map(&:reason).join("\n"))
  end

  # A NUL and two blank characters: 127 texts, of which the prover's first lists make 13.
  BLANK_WITH_NUL = [*SPACES, "\0"].repeated_permutation(3).map(&:join).select { |text| text.include?("\0") }.freeze
  FIRST_MADE = ["\0\0\0", *SPACES.flat_map { |space| [space + "\0\0", "\0" + space + space] }].freeze

  def test_a_rule_that_lists_the_first_blank_texts_with_a_nul_is_broken_by_another
    text = counterexample(self.class.notes { |n| n.text.length != 3 || !n.text.strip.empty? || n.text.match?(BLANK) || FIRST_MADE.include?(n.text) })

    assert_includes BLANK_WITH_NUL - FIRST_MADE, text
  end

  def test_a_rule_that_lists_every_blank_text_with_a_nul_is_not_proved
    assert_not_proved_for_lack_of_texts(self.class.notes { |n| n.text.length != 3 || !n.text.strip.empty? || n.text.match?(BLANK) || BLANK_WITH_NUL.include?(n.text) })
  end

  # Spaces that `strip` leaves beside a NUL, which it takes. Of two characters: a NUL then a wide space, or the other way.
  NUL_FIRST = WIDE.map { |space| "\0#{space}" }.freeze
  NUL_LAST = WIDE.map { |space| "#{space}\0" }.freeze

  def self.beside_a_nul(listed)
    notes { |n| n.text.length != 2 || n.text.match?(BLANK) || !n.text.strip.match?(BLANK) || n.text.strip.empty? || listed.include?(n.text) }
  end

  def test_a_rule_that_lists_every_nul_then_wide_space_is_broken_by_a_wide_space_then_a_nul
    assert_includes NUL_LAST, counterexample(self.class.beside_a_nul(NUL_FIRST))
  end

  def test_a_rule_that_lists_every_wide_space_beside_a_nul_is_not_proved
    assert_not_proved_for_lack_of_texts(self.class.beside_a_nul(NUL_FIRST + NUL_LAST))
  end

  # More texts of each kind are tried than the rule lists (the last comment of #196): one of each kind would all be
  # listed here.
  LISTED = ["\t", " ", "\n", "\0", "a", "b", "\u00A0", "\u0005"].freeze

  def test_a_rule_that_lists_the_first_text_of_each_kind_is_broken_by_another
    text = counterexample(notes_of_one_character(LISTED))

    assert_equal 1, text.length
    refute_includes LISTED, text
  end

  def notes_of_one_character(listed) = self.class.notes { |n| n.text.length != 1 || listed.include?(n.text) }

  # Join is only a part of SignUp, after Reserve, which refuses "a": the first text that the prover makes for a letter.
  module Members
    extend Pinky::Module
    exposes :sign_up
    exposes :reserve, :join, to: :flows

    class Held < Pinky::Event
      field :name, String
    end

    class Joined < Pinky::Event
      field :name, String
    end

    class Hold < Pinky::Aggregate
      field :name, String
      evolve { creates(Held) { |event| new(name: event.name) } }
    end

    class Member < Pinky::Aggregate
      field :name, String
      invariant("a one-letter name is b") { |member| member.name.length != 1 || member.name == "b" }
      invariant("nobody is called a") { |member| member.name != "a" }
      invariant("a name has two letters") { |member| member.name.length >= 2 }
      evolve { creates(Joined) { |event| new(name: event.name) } }
    end

    class Reserve < Pinky::Operation
      creates Hold
      emits Held
      input { field :name, String }
      requires("the name isn't a", refusal: :taken) { |input| input.name != "a" }
      requires("there is a name", refusal: :blank) { |input| !input.name.empty? }
      def decide(input) = [Held.new(name: input.name)]
    end

    class Join < Pinky::Operation
      creates Member
      emits Joined
      input { field :name, String }
      def decide(input) = [Joined.new(name: input.name)]
    end

    class SignUp < Pinky::Flow
      part Reserve
      part Join
    end
  end

  def test_a_flow_whose_first_part_refuses_the_first_text_is_played_with_another
    finding = findings(claim(Members, "a one-letter name is b")).first

    assert_equal :counterexample, finding.kind
    assert_equal 1, finding.input[:name].length
    refute_includes %w[a b], finding.input[:name]
    assert_equal :violation, finding.run.replay.last.verdict
  end

  # The number of an empty text says nothing, so it is left out by its length.
  def test_a_flow_whose_first_part_refuses_an_empty_text_is_played_with_another
    finding = findings(claim(Members, "a name has two letters")).first

    assert_equal :counterexample, finding.kind
    assert_equal 1, finding.input[:name].length
  end

  # Only "a" breaks it, and Reserve refuses it: no run breaks the rule, and Join alone does.
  def test_a_flow_whose_first_part_refuses_the_only_text_that_breaks_a_rule_has_no_counterexample
    claim = claim(Members, "nobody is called a")

    refute claim.proved?
    assert_equal [[:unconfirmed, { name: "a" }]], findings(claim).map { |finding| [finding.kind, finding.input] }
  end
end
