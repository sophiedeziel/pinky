# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require "pinky/internal/proof"

# The search and a replay know what a flow created by the parts that created it, and not by the names of the flow's
# answer, where a later part may give another id under the same name (#164).
class FlowCreatedIdTest < Minitest::Test
  # Two flows that open a counter and answer another one as counter_id: with `retire`, the later part changes the old
  # one; without it, it only reads an id that a pin kept.
  def self.counters(retire:)
    Module.new do
      extend Pinky::BoundedContext
      exposes :setup, :open_other, :bumping, :show_pin

      started = const_set(:Started, Class.new(Pinky::Event))
      started_vip = const_set(:StartedVip, Class.new(Pinky::Event))
      bumped = const_set(:Bumped, Class.new(Pinky::Event))
      noted = const_set(:Noted, Class.new(Pinky::Event) { field :same_id, Pinky::Id })
      pinned = const_set(:Pinned, Class.new(Pinky::Event) { field :target, Pinky::Id })
      counter = const_set(:Counter, Class.new(Pinky::Aggregate) do
        field :vip, Integer
        evolve do
          creates(started) { new(vip: 0) }
          creates(started_vip) { new(vip: 1) }
          on(bumped) { |one, _| one }
          on(noted) { |one, _| one }
        end
      end)
      pin = const_set(:Pin, Class.new(Pinky::Aggregate) do
        field :target, Pinky::Id
        evolve { creates(pinned) { |event| new(target: event.target) } }
      end)
      start = const_set(:Start, Class.new(Pinky::Operation) do
        creates counter
        emits started
        define_method(:decide) { |_| [started.new] }
      end)
      start_vip = const_set(:StartVip, Class.new(Pinky::Operation) do
        creates counter
        emits started_vip
        define_method(:decide) { |_| [started_vip.new] }
      end)
      keep = const_set(:Keep, Class.new(Pinky::Operation) do
        creates pin
        emits pinned
        input { field :counter_id, Pinky::Id }
        define_method(:decide) { |input| [pinned.new(target: input.counter_id)] }
      end)
      show_pin = const_set(:ShowPin, Class.new(Pinky::Operation) do
        reads pin
        answers :target
      end)
      note = const_set(:Retire, Class.new(Pinky::Operation) do
        changes counter
        emits noted
        input { field :old, Pinky::Id }
        answers :same_id
        define_method(:decide) { |_, input| [noted.new(same_id: input.old)] }
      end)
      bump = const_set(:Bump, Class.new(Pinky::Operation) do
        changes counter
        emits bumped
        define_method(:decide) { |_, _| [bumped.new] }
      end)
      const_set(:Setup, Class.new(Pinky::Flow) do
        part start
        part keep
      end)
      const_set(:OpenOther, Class.new(Pinky::Flow) do
        part start_vip
        part keep
        if retire
          part note, counter_id: :old_id, old: :previous_id, same_id: :counter_id
        else
          part show_pin, pin_id: :old_pin_id, target: :counter_id
        end
      end)
      const_set(:Bumping, Class.new(Pinky::Flow) do
        part bump
        ensures("only ordinary counters are bumped") { |_, after, _| after.counter.vip == 0 }
      end)
    end
  end

  Answered = counters(retire: false)
  Retired = counters(retire: true)

  def test_the_search_finds_the_break_on_a_counter_hidden_by_a_later_answer = assert_found(Answered)

  def test_the_search_finds_it_when_the_later_part_changes_the_old_counter = assert_found(Retired)

  def assert_found(mod)
    result = Pinky::Internal::Proof.run(mod, bounds: Pinky::Internal::Search::BOUNDS.with(steps: 3))
    bumping = mod.const_get(:Bumping)

    assert_equal [:violation], result.search.findings.map(&:kind).uniq
    finding = result.search.findings.find { |found| found.by == bumping }

    assert_equal %i[accepted violation], finding.run.replay.map(&:verdict).last(2)
    assert_equal finding.message, finding.run.replay.last.message
    assert_equal :runtime, result.levels.rules.find { |guarantee| guarantee.on == bumping }.level
    refute_predicate result.levels, :pass?
  end
end
