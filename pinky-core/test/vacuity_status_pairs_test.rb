# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/proof"

# A postcondition that only a pair of statuses which no step makes could break protects nothing (#195). A pair that a
# step makes, by one event, by several, by a line that keeps the status, or from a status that only a flow reaches,
# counts.
class VacuityStatusPairsTest < Minitest::Test
  Proof = Pinky::Internal::Proof

  # Orders with a machine of these lines, each [event, from, to]. Finish emits and decides `finish`, and keeps `rule`.
  # With `flow`, Archive moves an order to :archived, and only the flow Shelve calls it. A flow needs a module with a name.
  def self.orders(rule, lines: [], finish: %i[Finished], flow: false)
    @made = @made.to_i + 1
    const_set(:"Orders#{@made}", Module.new).module_eval do
      extend Pinky::BoundedContext
      exposes(*%i[place finish], *(:shelve if flow))
      events = %i[Placed Finished Archived Noted Reopened].to_h { |name| [name, const_set(name, Class.new(Pinky::Event))] }
      order = const_set(:Order, Class.new(Pinky::Aggregate) {
        machine :status, refusal: :wrong_status do
          on events[:Placed], to: :placed
          on events[:Finished], from: :placed, to: :done
          lines.each { |event, from, to| on events.fetch(event), from:, to: }
        end
        evolve do
          creates(events[:Placed]) { |_| new }
          [:Finished, *lines.map(&:first)].uniq.each { |name| on events[name] }
        end
      })
      const_set(:Place, Class.new(Pinky::Operation) {
        creates order
        emits events[:Placed]
        define_method(:decide) { |_input| [events[:Placed].new] }
      })
      decided = finish.map { |name| events.fetch(name) }
      const_set(:Finish, Class.new(Pinky::Operation) {
        changes order
        emits(*decided)
        ensures("the rule", &rule)
        define_method(:decide) { |_order, _input| decided.map(&:new) }
      })
      next self unless flow

      archive = const_set(:Archive, Class.new(Pinky::Operation) {
        changes order
        emits events[:Archived]
        define_method(:decide) { |_order, _input| [events[:Archived].new] }
      })
      const_set(:Shelve, Class.new(Pinky::Flow) { part archive })
      self
    end
  end

  NOT_PLACED_AGAIN = proc { |before, after, _| before.status != :done || after.status != :placed }

  def levels(rule, **) = Proof.run(self.class.orders(rule, **)).levels

  # The rules that protect nothing. What the search never reached is another finding, and not this one's.
  def vacuous(levels) = levels.vacuous.select { |one| one.what == :always_true }.map { |one| [one.what, one.subject.sentence] }

  def level(levels) = levels.rules.find { |one| one.sentence == "the rule" }.level

  # The case of #195: Finish only goes from :placed to :done.
  def test_a_rule_that_only_a_pair_no_step_makes_breaks_protects_nothing
    found = levels(NOT_PLACED_AGAIN)

    assert_equal [[:always_true, "the rule"]], vacuous(found)
    refute_equal :proved, level(found)
    message = found.vacuous.find { |one| one.what == :always_true }.message
    assert_includes message, "in each move that its machine allows"
    assert_includes message, "Next: remove it if the fields' limits or the machine already say so"
  end

  # Another operation's event moves an order from :done back to :placed: Finish's step still never does.
  def test_an_event_that_the_operation_does_not_emit_does_not_count
    assert_equal [[:always_true, "the rule"]], vacuous(levels(NOT_PLACED_AGAIN, lines: [[:Reopened, :done, :placed]]))
  end

  # Nor does a pair that no step makes show the rule false, as the level asks before it calls a rule proved (#172).
  # Its twin: a step from :done to :placed shows it.
  def test_a_pair_that_no_step_makes_does_not_show_a_rule_false
    assert_equal :not_found, falsified(NOT_PLACED_AGAIN)
    assert_equal :shown, falsified(NOT_PLACED_AGAIN, lines: [[:Finished, :done, :placed]])
  end

  def falsified(rule, **)
    finish = self.class.orders(rule, **).const_get(:Finish)
    Pinky::Internal::Prover::Solver.open do |solver|
      Proof::Ending.refused { Proof::Vacuity.new(solver).falsified(finish, finish.postconditions.first) }
    end
  end

  # Its twin: Finish also goes from :done to :placed, so a step breaks the rule.
  def test_a_rule_that_a_step_breaks_is_not_found
    found = levels(NOT_PLACED_AGAIN, lines: [[:Finished, :done, :placed]])

    assert_empty vacuous(found)
    refute_equal :proved, level(found)
  end

  # Finish starts from :archived too, which only the flow reaches: that pair counts.
  def test_a_status_that_only_a_flow_reaches_counts
    rule = proc { |before, _, _| before.status != :archived }
    found = levels(rule, lines: [[:Archived, :placed, :archived], [:Finished, :archived, :done]], flow: true)

    assert_empty vacuous(found)
    refute_equal :proved, level(found)
  end

  # A line with no to: keeps the status, so the step goes from :placed to :placed, and never to :done.
  def test_a_line_that_keeps_the_status_counts
    moves = proc { |before, after, _| before.status != after.status }
    assert_empty vacuous(levels(moves, lines: [[:Noted, :placed, nil]], finish: %i[Noted]))

    never_done = proc { |_, after, _| after.status != :done }
    assert_equal [[:always_true, "the rule"]], vacuous(levels(never_done, lines: [[:Noted, :placed, nil]], finish: %i[Noted]))
    # The status stays: it doesn't become nil.
    has_one = proc { |_, after, _| !after.status.nil? }
    assert_equal [[:always_true, "the rule"]], vacuous(levels(has_one, lines: [[:Noted, :placed, nil]], finish: %i[Noted]))
  end

  # Two events in one step take the order from :placed through :done to :archived.
  def test_several_events_in_one_step_count
    rule = proc { |before, after, _| before.status != :placed || after.status != :archived }
    found = levels(rule, lines: [[:Archived, :done, :archived]], finish: %i[Finished Archived])

    assert_empty vacuous(found)
    refute_equal :proved, level(found)
  end

  # A step that changes may decide no event, so the status may stay as it was.
  def test_a_step_that_decides_no_event_counts
    stays = proc { |before, after, _| before.status != :placed || after.status != :placed }

    assert_empty vacuous(levels(stays))
  end
end
