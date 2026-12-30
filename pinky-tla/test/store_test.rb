# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/evaluating"
require "pinky/internal/tla/evaluator/store"

# A store of which only some records are known. What depends on the others stops, and is never TRUE or FALSE.
class StoreTest < Minitest::Test
  include Evaluating

  Store = Evaluator::Store
  THREE = Pinky::Internal.id(Pinky::Aggregate, 3)

  # ONE has a record, TWO has none, and nothing is known about THREE.
  def store(value = 1) = Store.new({ ONE => record(aboard: value, capacity: 5) }, missing: [TWO])

  def assert_unfollowed(words, name, *given, **)
    assert_match(words, assert_raises(Evaluator::Unfollowed, name) { evaluate(name, *given, **) }.message)
  end

  def test_domain
    domain = evaluate("Domain", store)

    assert_equal [true, false], [evaluate("In", ONE, domain), evaluate("In", TWO, domain)]
    assert_unfollowed(/whether a store has a record/, "In", THREE, domain)
    assert_unfollowed(/every id/, "Counted", domain)
    assert_unfollowed(/every id/, "Same", domain, domain)
    assert_unfollowed(/every id/, "Within", domain, set(ONE))
    # What is asked of it is known, and a union with it can have more.
    assert evaluate("Within", set(ONE), domain)
  end

  def test_a_record_is_read_and_changed_where_it_is_known
    changed = evaluate("Boards", store, ONE)

    assert_equal [2, 9], %w[aboard capacity].map { |name| evaluate("Apply", changed, ONE).at(name) }
    { "Apply" => /a store that has nothing for an id/, "Boards" => /an EXCEPT for something that isn't there: an id/ }.each do |name, words|
      assert_unevaluated(words, name, store, TWO)
      assert_unfollowed(/whether a store has a record/, name, store, THREE)
    end
    assert_raises(Values::Unclear) { store.put(TWO, 1) }
    assert_raises(Evaluator::Unfollowed) { store.put(THREE, 1) }
  end

  def test_one_store_over_another
    one = map(TWO => record(aboard: 0, capacity: 1))
    joined = evaluate("Over", store, one)

    assert_equal [1, 0], [ONE, TWO].map { |id| joined.at(id).at("aboard") }
    assert_equal 1, evaluate("Over", store, map(ONE => record(aboard: 9, capacity: 9))).at(ONE).at("aboard")
    assert_unfollowed(/whether a store has a record/, "Over", store, map(THREE => record(aboard: 0, capacity: 1)))
    # What is on the left comes first, also for a record that nothing is known about, and the others stay the same ones.
    before = store
    nine = record(aboard: 9, capacity: 9)
    put = evaluate("Over", map(ONE => nine, THREE => nine), before)
    assert_equal [9, 9], [ONE, THREE].map { |id| put.at(id).at("aboard") }
    refute put.has?(TWO)
    assert evaluate("Same", evaluate("Over", map(ONE => nine), before), before.put(ONE, nine))
    refute evaluate("Same", evaluate("Over", map(ONE => nine), before), before)
    assert_unfollowed(/whether a store has a record/, "Same", put, before)
    assert_unfollowed(/whether two stores/, "Same", evaluate("Over", map(ONE => nine), before), store.put(ONE, nine))
    assert_unfollowed(/every record/, "Over", store, store)
  end

  def test_two_stores_are_the_same_when_only_what_is_known_can_differ
    before = store
    record = before.at(ONE)
    raised = before.put(ONE, record.put("aboard", 2))

    assert evaluate("Same", before, raised.put(ONE, record))
    refute evaluate("Same", before, raised)
    refute evaluate("Same", before, before.over(map(TWO => record)))
    refute evaluate("Same", before.over(map(TWO => record)), before)
    # The others of these may be different ones.
    [[store, store], [before, map(ONE => record)], [map(ONE => record), before], [before, Evaluator::Values::Function.new({})]].each { |pair| assert_unfollowed(/whether two stores|every record/, "Same", *pair) }
  end

  # Whatever a function answers, a store answers itself or stops.
  def test_nothing_else_is_asked_of_a_store_in_silence
    answered = %i[has? at put over under domain same?]
    left = Values::Function.public_instance_methods(false) - answered

    assert_equal %i[pairs values], left.sort
    left.each { |name| assert_raises(Evaluator::Unfollowed, name.to_s) { store.public_send(name) } }
    assert_unfollowed(/every record/, "TotalOf", store)
    assert_unfollowed(/every id/, "Every", evaluate("Domain", store), 1)
  end
end
