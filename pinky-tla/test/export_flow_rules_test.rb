# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# A flow's rule is followed with the states that it asks for, and no others (#253). A state that is wrongly left out would write a
# rule that says something else, in silence, so each rule here is compared with what comes of every state in every status.
class ExportFlowRulesTest < Minitest::Test
  include Exported

  Export = TLA::Export

  # A box has 4 statuses: with 3 of them, before and after, there are 4,096 combinations.
  BOXES = <<~'RUBY'
    module Labels
      extend Pinky::Module
      class Printed < Pinky::Event
        field :size, Integer
      end
      class Label < Pinky::Aggregate
        field :size, Integer, min: 0
        evolve { creates(Printed) { |event| new(size: event.size) } }
      end
      class Print < Pinky::Operation
        creates Label
        emits Printed
        input { field :size, Integer, min: 0 }
        def decide(input) = [Printed.new(size: input.size)]
      end
      exposes :print, to: :flows
    end
    module Boxes
      extend Pinky::Module
      class Made < Pinky::Event
        field :weight, Integer
      end
      class Moved < Pinky::Event
        field :by, Integer
      end
      class Shut < Pinky::Event; end
      class Lost < Pinky::Event; end
      class Box < Pinky::Aggregate
        field :weight, Integer, min: 0
        machine :status, refusal: :not_open do
          on Made, to: :open
          on Moved, from: :open, to: :moved
          on Moved, from: :moved
          on Shut, from: :moved, to: :shut
          on Lost, from: :shut, to: :lost
        end
        evolve do
          creates(Made) { |event| new(weight: event.weight) }
          on(Moved) { |box, event| box.with(weight: box.weight + event.by) }
          on Shut
          on Lost
        end
        def shut? = @status == :shut
      end
      class Make < Pinky::Operation
        creates Box
        emits Made
        input { field :weight, Integer, min: 0 }
        def decide(input) = [Made.new(weight: input.weight)]
      end
      class Move < Pinky::Operation
        changes Box
        emits Moved
        input { field :by, Integer, min: 0 }
        def decide(_, input) = [Moved.new(by: input.by)]
      end
      def self.heard(*one) = (@heard ||= []).concat(one)
      # Not called `label`: Pinky takes Boxes.label(after) for after.label, and refuses the flow.
      def self.size_of(side) = side.label.size
      def self.heavier?(before, after) = after.one.weight > before.one.weight
      class MoveTwo < Pinky::Flow
        part Move, box_id: :one_id
        part Move, box_id: :two_id
        part Labels::Print
        TWO
      end
      class MoveThree < Pinky::Flow
        part Move, box_id: :one_id
        part Move, box_id: :two_id
        part Move, box_id: :three_id
        THREE
      end
      class MakeOne < Pinky::Flow
        part Make, box_id: :one_id
        part Move, box_id: :two_id
        MAKE
      end
      exposes :make, :move, :move_two, :move_three, :make_one
    end
  RUBY

  NONE = 'ensures("nothing") { |_, _, input| input.by.nil? || true }'

  # The modules, with these rules in the flow of that name. Each is the inside of a block, and its own sentence.
  def boxes(rules, flow)
    written = rules.map { |rule| "ensures(#{rule.inspect}) { |before, after, input| #{rule} }" }.join("\n")
    given = { "TWO" => "MoveTwo", "THREE" => "MoveThree", "MAKE" => "MakeOne" }
    app(BOXES, given.transform_values { |name| name == flow ? written : "" })
  end

  # What is found of each rule, by its sentence: with the states that it asks for, and with all of them.
  def followed(rules, flow = "MoveTwo", split: [])
    modules = boxes(rules, flow)
    slice = Pinky::Internal::Slice.of(modules.last.const_get(:Box, false), modules)
    found = slice.flows.map(&:flow).find { |one| one.name == "Boxes::#{flow}" }
    seen = found.parts.to_h do |part|
      created = part.operation.verb == :creates
      [part.aggregate_name, Export::Code::Seen.new(kind: part.operation.aggregate, before: ("#{part.aggregate_name} before" unless created), after: "#{part.aggregate_name} after")]
    end
    Pinky::Internal::Proof::Ending.refused do
      Pinky::Internal::Prover::Solver.open do |solver|
        some = Export::Code.new(solver, @folder).flow_postconditions(found, seen, split)
        found.postconditions.to_h { |rule| [rule.sentence, [some.fetch(rule), every(Export::Following.new(solver, @folder), found, rule, seen, split)]] }
      end
    end
  end

  # The rule with each state there from the start, whether it asks for it or not.
  def every(following, flow, rule, seen, split)
    states = seen.values.flat_map(&:states)
    hidden = flow.plan.sights.select { |_, sight| sight.hidden? }.keys
    shown = seen.except(*hidden, *split)
    place = following.written(rule.condition.source_location.join(":"))
    following.follow([*states, Export::Subject.input(flow.plan.input)], place:) do |*given|
      by_owner = states.map(&:owner).zip(given).to_h
      before, after = %i[before after].map do |side|
        shown.to_h { |name, one| [name, flow.plan.sights.fetch(name).of(by_owner[one.public_send(side)])] }.then { |all| Pinky::Internal::Seen.new(all, hidden, split) }
      end
      rule.holds?(before, after, given.last)
    end
  end

  # The same tree in each combination of all the statuses. Gives the states that the rule was followed with.
  def assert_same(rule, some, all)
    places = some.owners.map { |owner| all.owners.index(owner) }
    all.trees.each { |statuses, tree| assert_equal tree, some.trees.fetch(statuses.values_at(*places)), "#{rule} in #{statuses.inspect}" }
    some.owners - ["input"]
  end

  def gaps(result) = result.trees.values.flat_map { |tree| Export::Tree.leaves(tree) }.grep(Export::Unfollowed).uniq

  # Each rule with the states that it needs. The second of each pair is its twin.
  ASKED = {
    # On one path only.
    "input.by > 0 || after.one.weight == before.one.weight" => ["one before", "one after"],
    "input.by > 0 || input.by == 0" => [],
    # On a path that only shows once another state is there.
    "after.one.weight > 5 || after.two.status == :shut" => ["one after", "two after"],
    "after.one.weight > 5 || after.one.status == :shut" => ["one after"],
    # What it makes of the stop would be the rule: false or true.
    "begin; after.one.weight > 3; rescue Exception; false; end" => ["one after"],
    "begin; after.one.weight > 3; rescue Exception; true; end" => ["one after"],
    "begin; after.one.weight > 3; ensure; after.two; end" => ["one after", "two after"],
    # What goes on after the stop all the same is thrown away with it.
    "[1, 2].each { begin; after.one.weight; ensure; next; end }; after.one.weight > 3" => ["one after"],
    # Through code of its own, and through a status that no method is asked for.
    "Boxes.heavier?(before, after)" => ["one before", "one after"],
    "after.one.shut? == before.one.shut?" => ["one before", "one after"],
    "after.two.instance_variable_get(:@status) == :shut" => ["two after"],
    "after.one.respond_to?(:weight) && input.by >= 0" => ["one after"],
    # All of them, and none.
    "before.one.status == before.two.status && after.one.status == after.two.status" => ["one before", "one after", "two before", "two after"],
    "input.by >= 0" => []
  }.freeze

  def test_a_rule_says_the_same_as_with_every_state
    followed(ASKED.keys).each do |rule, (some, all)|
      assert_empty gaps(some), rule
      assert_equal ASKED.fetch(rule), assert_same(rule, some, all), rule
    end
  end

  # Nothing of the rule runs after it asked for a state that isn't there: not with nil in its place, and not in a rescue. It could go
  # on without end there, or start again.
  def test_a_rule_does_not_go_on_after_the_stop
    rule = "begin; box = after.one; Boxes.heard(box.class); box.weight > 3; rescue Exception; Boxes.heard(:rescued); false; end"
    some, all = followed([rule]).fetch(rule)

    assert_empty gaps(some)
    assert_equal ["one after"], assert_same(rule, some, all)
    assert_equal [Object.const_get(:Boxes).const_get(:Box, false)], Object.const_get(:Boxes).heard.uniq
  end

  # What a rule may not ask for is no state of its own, and it isn't followed, as with every state.
  def test_a_name_that_a_rule_may_not_ask_for_is_not_followed
    # A flow whose own block asks for a hidden name isn't declared at all, so this one asks for it in other code.
    asked = ["Boxes.size_of(after) > 0", "begin; Boxes.size_of(after); rescue ::Pinky::Violation; input.by > 0; end", "after.nobody.weight > 0", "after.respond_to?(:one)"]
    followed(asked).each do |rule, (some, all)|
      assert_empty assert_same(rule, some, all), rule
      assert_equal rule.start_with?("begin") ? 0 : 1, gaps(some).size, rule
    end
    rule = "after.two.weight > 0"
    some, all = followed([rule], split: [:two]).fetch(rule)
    assert_empty assert_same(rule, some, all)
    assert_match(/asked for two, which stood for two aggregates/, gaps(some).first.reason)
    some, all = followed([rule]).fetch(rule)
    assert_equal ["two after"], assert_same(rule, some, all)
    assert_empty gaps(some)
  end

  # There is no state before for a box that the flow makes, so nothing is asked for again and again.
  def test_a_state_that_the_flow_creates_was_not_there_before
    rules = { "before.one.nil?" => [], "before.two.nil?" => ["two before"], "before.one.nil? && after.one.weight == input.weight" => ["one after"] }
    followed(rules.keys, "MakeOne").each do |rule, (some, all)|
      assert_equal rules.fetch(rule), assert_same(rule, some, all), rule
      assert_empty gaps(some), rule
    end
  end

  # The whole export: three boxes with four statuses each, of which a rule needs one, or all of them (found by storefront on #246).
  def test_only_a_rule_that_asks_for_too_many_states_is_left_open
    all = "[after, before].all? { |side| [side.one, side.two, side.three].all? { |box| box.status != :lost } }"
    modules = boxes(["after.three.weight >= before.three.weight", all], "MoveThree")
    found = TLA::Export.of(modules.last.const_get(:Box, false), modules, folder: @folder)

    assert_match(/box_after\[three_id\]\.weight >= box_before\[three_id\]\.weight$/, definition(found, "MoveThree_ensures"))
    assert_equal 1, found.gaps.size
    assert_match(/: it is about at least \d states, which can be in \d+ combinations of statuses, and Pinky follows 1000 at most$/, found.gaps.first.to_s)
    assert_match(/NotFollowed\("app\/boxes\.rb:\d+", TRUE\)$/, definition(found, "MoveThree_ensures"))
    assert_checked found
  end
end
