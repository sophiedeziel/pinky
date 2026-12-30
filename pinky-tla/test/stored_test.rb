# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/stored"

# What an operation leaves, kept as plain data and made again in another walk.
class StoredTest < Minitest::Test
  Prover = Pinky::Internal::Prover
  Stored = Pinky::Internal::TLA::Conformance::Stored

  class Held < Pinky::Event; end
  class Box < Pinky::Aggregate
    field :number, Integer
    field :text, String
    field :owner, Pinky::Id
    machine :status, refusal: :gone do
      on Held, to: :held
    end
  end

  def state(number: 1, text: "a", owner: Pinky::Internal.id(Box, "one"), status: :held)
    Pinky::Internal::Proof.state(Box, { number:, text:, owner: }, status)
  end

  # What the block leaves on each path, with the unknowns of that walk.
  def left(&block)
    Prover::Exploration.paths(:a, :b) { |a, b| [block.call(a, b), { a:, b: }] }.map { |path| path.outcome.value }
  end

  # Read after the walk: during one, nothing may be asked this way.
  def read(value, name) = Kernel.instance_method(:instance_variable_get).bind_call(value, name)
  def term(value) = read(value, :@term).to_smt

  # The state made again, in a walk of its own.
  def again(stored)
    paths = Prover::Exploration.paths(:a, :b) { |a, b| stored.again({ a:, b: }) }
    assert_equal 1, paths.size
    paths.fetch(0).outcome.value
  end

  def test_a_number_is_computed_again_as_it_was
    { "a" => ->(a, _) { a }, "a + b" => ->(a, b) { a + b }, "a - b" => ->(a, b) { a - b }, "b - a" => ->(a, b) { b - a }, "-a" => ->(a, _) { -a }, "a * b" => ->(a, b) { a * b },
      "a / 7" => ->(a, _) { a / 7 }, "a % 7" => ->(a, _) { a % 7 }, "all of them" => ->(a, b) { (((a - 3) * b) / 5) - -(b % 2) } }.each do |name, compute|
      state, known = left { |a, b| state(number: compute.call(a, b)) }.fetch(0)
      was = term(state.number)
      assert_equal was, term(again(Stored.of(state, known)).number), name
    end
  end

  def test_texts_ids_real_values_and_the_status_are_kept
    state, known = left { |a, b| state(number: 5, text: Prover::SymbolicText.new(a, b), owner: Prover::SymbolicId.new(b)) }.fetch(0)
    stored = Stored.of(state, known)
    made = again(stored)
    assert_equal [5, "|unknown a|", "|unknown b|", :held], [made.number, term(read(made.text, :@length)), term(read(made.text, :@characters)), made.status]
    # The same text and the same id, so nothing is asked.
    same = Prover::Exploration.paths(:a, :b) { |a, b| stored.again({ a:, b: }).then { |made| [made.text == Prover::SymbolicText.new(a, b), made.owner == Prover::SymbolicId.new(b)] } }
    assert_includes same.map { |path| path.outcome.value }, [true, true]

    real = Stored.of(*left { state() }.fetch(0))
    assert_equal ["a", Pinky::Internal.id(Box, "one")], again(real).then { |one| [one.text, one.owner] }
  end

  # Of a stripped text it is known whether anything is left, which isn't the same as for the whole one.
  def test_a_stripped_text_stays_one
    stripped = Stored.of(*left { |a, b| state(text: Prover::SymbolicText.new(a, b).strip) }.fetch(0))
    whole = Stored.of(*left { |a, b| state(text: Prover::SymbolicText.new(a, b)) }.fetch(0))
    asked = ->(stored) { Prover::Exploration.paths(:a, :b) { |a, b| stored.again({ a:, b: }).text.empty? }.map { |path| path.conditions.map(&:to_smt) } }
    refute_equal asked.call(whole), asked.call(stripped)
    assert_match(/unknown b/, asked.call(stripped).join)
  end

  def test_two_paths_that_leave_the_same_are_one
    all = left { |a, b| a > 3 ? state(number: b + 1) : state(number: b + 1) }.map { |state, known| Stored.of(state, known) }
    assert_equal [2, 1], [all.size, all.uniq.size]
    assert_equal 2, left { |a, b| state(number: a > 3 ? b + 1 : b + 2) }.map { |state, known| Stored.of(state, known) }.uniq.size
  end

  def refuse(words, state, known) = assert_match(words, assert_raises(Stored::Unkept) { Stored.of(state, known) }.message)

  # Nothing here is guessed.
  def test_what_is_not_listed_is_refused
    apply = Prover::Term.method(:apply)
    a = Prover::Term::Unknown.new(:a)
    _, known = left { |*| nil }.fetch(0)
    number = ->(term) { [state(number: Prover::SymbolicInteger.new(term, read(known.fetch(:a), :@walk))), known] }
    { "abs" => apply.call(:abs, a), "div" => apply.call(:div, a, Prover::Term::Unknown.new(:b)), "mod" => apply.call(:mod, a, Prover::Term::Constant.new(-2)),
      "ite" => apply.call(:ite, a, a, a) }.each { |name, term| refuse(/computed with #{name}/, *number.call(term)) }
    refuse(/computed with abs/, *number.call(apply.call(:+, a, apply.call(:abs, a))))
    refuse(/a value that Pinky can't make again/, *left { state(number: 1.5) }.fetch(0))
    odd = Box.allocate
    { number: 1, text: Class.new(String).new("a"), owner: nil, status: :held }.each { |name, value| odd.instance_variable_set(:"@#{name}", value) }
    refuse(/a value that Pinky can't make again/, *left { odd }.fetch(0))
    # Proof.state makes a plain text of it, as production does.
    assert_equal String, again(Stored.of(*left { state(text: Class.new(String).new("a")) }.fetch(0))).text.class
  end

  # The app kept it: there it stood for another value.
  def test_a_value_of_another_path_is_refused
    kept = nil
    paths = left { |a, b| (kept ||= b) && a > 3 ? state(number: kept) : state(number: kept) }
    assert_equal 2, paths.size
    assert_kind_of Stored, Stored.of(*paths.fetch(0))
    refuse(/an unknown value of another path/, *paths.fetch(1))
    text = nil
    paths = left { |a, b| (text ||= Prover::SymbolicText.new(b, b)) && a > 3 ? state(text:) : state(text:) }
    refuse(/an unknown value of another path/, *paths.fetch(1))
  end
end
