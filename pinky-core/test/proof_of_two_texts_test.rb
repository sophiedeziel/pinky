# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/proof"
require_relative "support/claims"

# Rules that compare two texts that nobody knows. Each one that is proved has a twin with a mistake, which a run breaks.
class ProofOfTwoTextsTest < Minitest::Test
  include Claims

  # A letter with a sender and a receiver, who are never the same person.
  def self.post(send: proc { |i| i.from != i.to }, forward: proc { |letter, i| i.to != letter.from }, moved: proc { |_letter, i| i.to }, rule: proc { |letter| letter.from != letter.to })
    Module.new do
      extend Pinky::BoundedContext
      exposes :send_letter, :forward
      sent = const_set(:Sent, Class.new(Pinky::Event) { field :from, String; field :to, String })
      forwarded = const_set(:Forwarded, Class.new(Pinky::Event) { field :to, String })
      letter = const_set(:Letter, Class.new(Pinky::Aggregate) {
        field :from, String
        field :to, String
        invariant("nobody writes to themselves", &rule)
        evolve do
          creates(sent) { |event| new(from: event.from, to: event.to) }
          on(forwarded) { |one, event| one.with(to: event.to) }
        end
      })
      const_set(:SendLetter, Class.new(Pinky::Operation) {
        creates letter
        emits sent
        input { field :from, String; field :to, String }
        requires("it is for someone else", refusal: :same, &send)
        define_method(:decide) { |input| [sent.new(from: input.from, to: input.to)] }
      })
      const_set(:Forward, Class.new(Pinky::Operation) {
        changes letter
        emits forwarded
        input { field :to, String }
        requires("it is for someone else", refusal: :same, &forward)
        ensures("it is for the one who was named") { |_before, after, input| after.to == input.to }
        ensures("the sender stays") { |before, after, _input| after.from == before.from }
        define_method(:decide) { |one, input| [forwarded.new(to: moved.call(one, input))] }
      })
    end
  end

  def assert_broken(mod, sentence)
    claim = claim(mod, sentence)
    found = findings(claim).find { |finding| finding.kind == :counterexample } or flunk "no run breaks #{sentence}: #{findings(claim).map(&:message)}"

    refute_predicate claim, :proved?
    assert_equal :violation, found.run.replay.last.verdict
    found
  end

  def test_a_comparison_in_a_guard_an_invariant_and_a_postcondition_is_proved
    assert_equal [true] * 3, claims(self.class.post).map(&:proved?)
  end

  def test_a_guard_that_compares_the_wrong_texts_is_broken_by_a_run
    found = assert_broken(self.class.post(forward: proc { |letter, i| i.to != letter.to }), "nobody writes to themselves")

    assert_equal found.state.from, found.input[:to]
    assert_broken(self.class.post(send: proc { |_| true }), "nobody writes to themselves").then { |one| assert_equal one.input[:from], one.input[:to] }
  end

  # A guard that lets one kind of equal texts pass.
  def test_a_guard_that_is_wrong_for_some_texts_only_is_broken_by_a_run
    { "" => proc { |i| i.from != i.to || i.to.empty? }, "é" => proc { |i| i.from != i.to || i.to == "é" }, "\u00A0" => proc { |i| i.from != i.to || i.to == "\u00A0" } }.each do |text, guard|
      assert_equal({ from: text, to: text }, assert_broken(self.class.post(send: guard), "nobody writes to themselves").input)
    end
    blank = assert_broken(self.class.post(send: proc { |i| i.from != i.to || (i.to.strip.empty? && !i.to.empty?) }), "nobody writes to themselves").input

    assert_equal [blank[:to], ""], [blank[:from], blank[:to].strip]
  end

  def test_a_comparison_in_decide_is_followed
    right = self.class.post(forward: proc { |_, _| true }, moved: proc { |letter, i| i.to == letter.from ? letter.to : i.to })
    wrong = self.class.post(forward: proc { |_, _| true }, moved: proc { |letter, i| i.to == letter.to ? letter.from : i.to })

    assert_predicate claim(right, "nobody writes to themselves"), :proved?
    assert_broken(wrong, "nobody writes to themselves")
    assert_broken(right, "it is for the one who was named")
  end

  # To Ruby, one letter written in two ways is two texts.
  def test_texts_that_only_look_the_same_are_different
    looks = self.class.post(rule: proc { |letter| letter.from != letter.to && !(letter.from == "\u00C5" && letter.to == "\u212B") })

    assert_equal({ from: "\u00C5", to: "\u212B" }, assert_broken(looks, "nobody writes to themselves").input)
  end

  # The texts are made one after the other, so each has to fit what was made of the others.
  def test_a_finding_is_played_with_texts_that_fit_each_other
    rules = {
      "equal, and not blank" => proc { |l| l.from != l.to || l.from.strip.empty? },
      "different, of one length" => proc { |l| l.from == l.to || l.from.length != l.to.length || l.from.empty? },
      "different, and both blank" => proc { |l| l.from == l.to || l.from.length != 1 || l.to.length != 1 || !l.from.strip.empty? || !l.to.strip.empty? },
      "equal, and not one of these" => proc { |l| l.from != l.to || l.from.length != 1 || %w[a b c].include?(l.from) || l.to == "d" },
      "different, and one is known" => proc { |l| l.from == l.to || l.from != "a" || l.to.length != 1 }
    }
    rules.each do |name, rule|
      mod = self.class.post(send: proc { |_| true }, rule:)
      input = assert_broken(mod, "nobody writes to themselves").input

      assert_equal name.start_with?("equal"), input[:from] == input[:to], name
      refute(rule.call(mod.const_get(:Letter).new(**input)), name)
    end
  end

  # Five texts, each compared with the next one only: what is made for one has to be made for all of them (chirp's, #304).
  def self.chain(guard)
    names = %i[first second third fourth last]
    Module.new do
      extend Pinky::BoundedContext
      exposes :link
      linked = const_set(:Linked, Class.new(Pinky::Event) { names.each { |name| field name, String } })
      chain = const_set(:Chain, Class.new(Pinky::Aggregate) {
        names.each { |name| field name, String }
        invariant("a long chain ends blank") { |one| one.first.length != 281 || one.last.strip.empty? }
        evolve { creates(linked) { |event| new(**names.to_h { |name| [name, event.public_send(name)] }) } }
      })
      const_set(:Link, Class.new(Pinky::Operation) {
        creates chain
        emits linked
        input { names.each { |name| field name, String } }
        requires("each is the next one", refusal: :broken_chain) { |input| names.each_cons(2).all? { |one, other| input.public_send(one) == input.public_send(other) } }
        requires("the chain is allowed", refusal: :not_allowed, &guard)
        define_method(:decide) { |input| [linked.new(**names.to_h { |name| [name, input.public_send(name)] })] }
      })
    end
  end

  def test_a_finding_about_a_chain_of_texts_is_played_with_one_text_for_all
    input = assert_broken(self.class.chain(proc { |_| true }), "a long chain ends blank").input

    assert_equal 1, input.values.uniq.size
    assert_equal [281, false], [input[:last].length, input[:last].strip.empty?]
    # Its twin asks the first one what the rule asks of the last.
    assert_predicate claim(self.class.chain(proc { |i| i.first.strip.empty? }), "a long chain ends blank"), :proved?
  end
end
