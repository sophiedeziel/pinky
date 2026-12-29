# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/proof"

# Whether a call is given what it asks for. `judge` asks it first, and the prover can follow it, which it can't follow the
# words of a refusal.
class AttemptFitsTest < Minitest::Test
  include Pinky::Internal

  class Opened < Pinky::Event
    field :limit, Integer
  end

  class Account < Pinky::Aggregate
    field :limit, Integer
    evolve do
      creates(Opened) { |event| new(limit: event.limit) }
    end
  end

  class Limited < Pinky::Event
    field :limit, Integer
  end
  Account.evolve { on(Limited) { |account, event| account.with(limit: event.limit) } }

  class Open < Pinky::Operation
    creates Account
    emits Opened
    input { field :limit, Integer, min: 1, max: 500 }
    def decide(input) = [Opened.new(limit: input.limit)]
  end

  class Limit < Pinky::Operation
    changes Account
    emits Limited
    input do
      field :limit, Integer, min: 1, max: 500
      field :reason, String
      field :by, Pinky::Id
    end
    def decide(_account, input) = [Limited.new(limit: input.limit)]
  end

  ID = Pinky::Internal.id(Account, 1)
  OTHER = Pinky::Internal.id(Pinky::Aggregate, 1)
  RIGHT = { account_id: ID, limit: 5, reason: "a", by: OTHER }.freeze

  def test_a_call_fits_exactly_when_it_is_not_refused_for_its_input
    wrong = [{ limit: 0 }, { limit: 501 }, { limit: "5" }, { limit: 5.0 }, { limit: nil }, { account_id: OTHER }, { account_id: 1 }, { reason: "\xFF" }, { reason: "é".encode("ISO-8859-1") },
             { reason: :a }, { by: "a" }, { more: 1 }].map { |change| RIGHT.merge(change) } + RIGHT.keys.map { |name| RIGHT.except(name) } + [{}, RIGHT.except(:limit).merge(limits: 5)]
    right = [RIGHT, *[1, 500].map { |limit| RIGHT.merge(limit:) }, RIGHT.merge(by: ID), RIGHT.merge(reason: ""), RIGHT.merge(reason: "a".encode("US-ASCII")), RIGHT.to_a.reverse.to_h]
    attempt = Attempt.new(Limit)

    wrong.each do |values|
      refute attempt.fits?(values), values.inspect
      assert_equal :invalid_input, attempt.judge(values).code, values.inspect
    end
    right.each do |values|
      assert attempt.fits?(values), values.inspect
      assert_equal [values[:account_id], values.except(:account_id)], attempt.judge(values).then { |id, input| [id, input.to_h] }
    end
    assert_equal [true, false, false], [{ limit: 1 }, { limit: 0 }, { limit: 1, account_id: ID }].map { |values| Attempt.new(Open).fits?(values) }
  end

  # The words, and which field gives them, are what they were.
  def test_the_first_field_that_is_wrong_gives_the_words
    judged = ->(values) { Attempt.new(Limit).judge(values).message }

    assert_equal "account_id must be an id of AttemptFitsTest::Account, got an id of Pinky::Aggregate", judged.call(RIGHT.merge(account_id: OTHER, limit: 0))
    assert_equal ["limit must be at least 1, got 0", "limit must be at most 500, got 501"], [0, 501].map { |limit| judged.call(RIGHT.merge(limit:, reason: 1)) }
    assert_equal "limit is missing", judged.call(RIGHT.except(:limit, :by))
    assert_equal "limits is not known here. Did you mean limit?", judged.call(RIGHT.except(:limit).merge(limits: 5))
  end

  # For every number: 1 to 500 fit, and nothing else. The walk stops at no limit.
  def test_the_prover_follows_it_past_each_limit
    paths = Prover::Exploration.paths(:limit) { |limit| Attempt.new(Limit).fits?(RIGHT.merge(limit:)) }
    limit = Prover::Term::Unknown.new(:limit)
    inside = Prover::Term.apply(:and, Prover::Term.apply(:<=, Prover::Term::Constant.new(1), limit), Prover::Term.apply(:<=, limit, Prover::Term::Constant.new(500)))

    assert_equal [false, false, true], paths.map { |path| path.outcome.value }.sort_by(&:to_s)
    Prover::Solver.open do |z3|
      paths.each do |path|
        against = path.outcome.value ? Prover::Term.apply(:not, inside) : inside
        assert_instance_of Prover::Unsatisfiable, z3.ask([*path.conditions, against], [:limit])
      end
    end
  end
end
