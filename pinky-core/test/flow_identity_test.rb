# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require "pinky/internal/proof"

# A flow's rules see each aggregate as it was before the first part that touched it and as it is after the last one, by
# its id and not by the name a part gives it (#146, RFC 0004).
class FlowIdentityTest < Minitest::Test
  module Counts
    extend Pinky::BoundedContext
    exposes :start, :show_counter, :add_pair, :add_twice, :start_and_add, :add_then_switch, :add_child, :add_both

    class Started < Pinky::Event
    end

    class Increased < Pinky::Event
    end

    class Noted < Pinky::Event
      field :same_id, Pinky::Id
    end

    class Counter < Pinky::Aggregate
      field :n, Integer

      evolve do
        creates(Started) { new(n: 0) }
        on(Increased) { |counter, _| counter.with(n: counter.n + 1) }
        on(Noted) { |counter, _| counter }
      end
    end

    class Start < Pinky::Operation
      creates Counter
      emits Started
      def decide(_input) = [Started.new]
    end

    class Increase < Pinky::Operation
      changes Counter
      emits Increased
      def decide(_counter, _input) = [Increased.new]
    end

    # Answers an id it is given, so that a flow has two names for the aggregate it created.
    class Note < Pinky::Operation
      changes Counter
      emits Noted
      input { field :other_id, Pinky::Id }
      answers :same_id
      def decide(_counter, input) = [Noted.new(same_id: input.other_id)]
    end

    # Answers another counter's id under the name the flow already uses, so that one name stands for two counters.
    class Switch < Pinky::Operation
      changes Counter
      emits Noted
      input { field :other_id, Pinky::Id }
      answers :same_id
      def decide(_counter, input) = [Noted.new(same_id: input.other_id)]
    end

    class ShowCounter < Pinky::Operation
      reads Counter
      answers :n
    end

    class AddPair < Pinky::Flow
      part Increase, counter_id: :first_id
      part Increase, counter_id: :second_id

      ensures("the first counter grows by exactly one") { |before, after, _| after.first.n == before.first.n + 1 }
      ensures("the second counter grows by exactly one") { |before, after, _| after.second.n == before.second.n + 1 }
    end

    class AddTwice < Pinky::Flow
      part Increase, counter_id: :first_id
      part Increase, counter_id: :second_id

      ensures("each name sees the whole increase of one counter") do |before, after, input|
        more = input.first_id == input.second_id ? 2 : 1
        after.first.n == before.first.n + more && after.second.n == before.second.n + more
      end
    end

    class AddThenSwitch < Pinky::Flow
      part Increase
      part Switch, same_id: :counter_id
      part Increase

      ensures("the counter grows by one") { |before, after, _| after.counter.n == before.counter.n + 1 }
    end

    # Two counters changed under two names, with a rule that reads only `after`, as chirp's Block does its two lists.
    class AddBoth < Pinky::Flow
      part Increase, counter_id: :blocker_id
      part Increase, counter_id: :blockee_id

      ensures("one counter under both names shows one state") do |_, after, input|
        input.blocker_id != input.blockee_id || after.blocker.n == after.blockee.n
      end
    end

    # One counter changed and another created, under two names, as tickoff's AddSubtask: each is judged by itself.
    class AddChild < Pinky::Flow
      part Increase, counter_id: :parent_id
      part Start, counter_id: :child_id

      ensures("the parent grows by one") { |before, after, _| after.parent.n == before.parent.n + 1 }
      ensures("the child is new, and the parent wasn't") { |before, after, _| before.child.nil? && before.parent && after.child.n == 0 }
    end

    # A creating part, then changing parts on the new id, under the name it was created with and under another one.
    class StartAndAdd < Pinky::Flow
      part Start
      part Note, other_id: :counter_id, same_id: :again_id
      part Increase
      part Increase, counter_id: :again_id

      ensures("a new counter wasn't there before, under either name") { |before, _, _| before.counter.nil? && before.again.nil? }
      ensures("both names see both increases") { |_, after, _| after.counter.n == 2 && after.again.n == 2 }
    end
  end

  def count(id) = Counts.show_counter(counter_id: id).value.fetch(:n)

  def test_one_id_under_two_names_is_judged_on_the_whole_flow_and_rolled_back
    Pinky.from_empty do
      id = Counts.start.value.fetch(:counter_id)

      error = assert_raises(Pinky::Violation) { Counts.add_pair(first_id: id, second_id: id) }
      assert_match(/AddPair broke the rule "the first counter grows by exactly one"/, error.message)
      assert_equal 0, count(id)
    end
  end

  def test_two_ids_are_judged_each_by_itself
    Pinky.from_empty do
      first, second = Array.new(2) { Counts.start.value.fetch(:counter_id) }

      assert_predicate Counts.add_pair(first_id: first, second_id: second), :ok?
      assert_predicate Counts.add_twice(first_id: first, second_id: second), :ok?
      assert_equal [2, 2], [count(first), count(second)]
    end
  end

  def test_a_rule_that_reads_only_after_sees_the_last_state_under_both_names
    Pinky.from_empty do
      one, two, three = Array.new(3) { Counts.start.value.fetch(:counter_id) }

      assert_predicate Counts.add_both(blocker_id: one, blockee_id: two), :ok?
      assert_predicate Counts.add_both(blocker_id: three, blockee_id: three), :ok?
    end
  end

  def test_a_rule_that_expects_both_increases_passes_on_one_id
    Pinky.from_empty do
      id = Counts.start.value.fetch(:counter_id)

      assert_predicate Counts.add_twice(first_id: id, second_id: id), :ok?
      assert_equal 2, count(id)
    end
  end

  def test_a_changed_and_a_created_counter_are_two
    Pinky.from_empty do
      parent = Counts.start.value.fetch(:counter_id)

      assert_predicate Counts.add_child(parent_id: parent), :ok?
    end
  end

  def test_a_counter_created_in_the_flow_is_seen_under_both_names
    Pinky.from_empty do
      made = Counts.start_and_add

      assert_predicate made, :ok?
      assert_equal 2, count(made.value.fetch(:counter_id))
    end
  end

  # Before, its rule was given the first counter before and the second one after, and passed on neither.
  def test_a_name_that_stood_for_two_aggregates_is_not_given_to_a_rule
    Pinky.from_empty do
      first, second = Array.new(2) { Counts.start.value.fetch(:counter_id) }

      error = assert_raises(Pinky::Violation) { Counts.add_then_switch(counter_id: first, other_id: second) }

      assert_match(/asked for counter, which stood for two aggregates in this call, .*\nNext: /, error.message)
      assert_equal [0, 0], [count(first), count(second)]
      # With one counter the name means one aggregate, and the rule sees both increases.
      error = assert_raises(Pinky::Violation) { Counts.add_then_switch(counter_id: first, other_id: first) }
      assert_match(/broke the rule "the counter grows by one"/, error.message)
    end
  end

  def test_the_search_finds_one_id_given_twice_and_no_rule_it_breaks_is_searched
    result = Pinky::Internal::Proof.run(Counts, bounds: Pinky::Internal::Search::BOUNDS.with(steps: 2, per_kind: 1))
    pair, switch = %i[AddPair AddThenSwitch].map { |name| Counts.const_get(name) }
    finding = result.search.findings.find { |found| found.by == pair }

    assert_equal :violation, finding.kind
    assert_equal [Counts.const_get(:Start), pair], finding.run.steps.map(&:operation)
    assert_equal finding.run.steps.last.values[:first_id], finding.run.steps.last.values[:second_id]
    assert_equal %i[accepted violation], finding.run.replay.map(&:verdict)
    assert_equal finding.message, finding.run.replay.last.message
    # AddBoth, AddTwice, AddChild and StartAndAdd keep their rules.
    assert_equal [pair, switch], result.search.findings.map { |found| found.run.steps.last.operation }.uniq.sort_by(&:name)
    levels = result.levels.rules.select { |guarantee| [pair, switch].include?(guarantee.on) }
    assert_equal %i[runtime runtime runtime], levels.map(&:level)
    refute_predicate result.levels, :pass?
  end
end
