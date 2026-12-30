# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

# The passes of RFC 0008's ferry company.
class AggregateTest < Minitest::Test
  include Misdeclared

  class PassIssued < Pinky::Event
    field :rides, Integer
  end

  class RidesUsed < Pinky::Event
    field :rides, Integer
  end

  class PassFramed < Pinky::Event
  end

  class PassLost < Pinky::Event
  end

  class Pass < Pinky::Aggregate
    field :rides_left, Integer

    invariant("a pass never has fewer than zero rides left", refusal: :not_enough_rides, next: "Buy more rides.") do |pass|
      pass.rides_left >= 0
    end
    invariant("rides are few", accept: :searched, because: "an example") { |pass| pass.rides_left < 100 }

    evolve do
      creates(PassIssued) { |event| new(rides_left: event.rides) }
      on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
      on PassFramed
    end
  end

  def issued(rides) = PassIssued.new(rides:)
  def used(rides) = RidesUsed.new(rides:)

  def aggregate(&) = Class.new(Pinky::Aggregate) { field :rides_left, Integer }.tap { |kind| kind.class_eval(&) }

  def test_a_state_is_the_fold_of_its_events
    assert_equal Pass.new(rides_left: 6), Pass.evolve.fold([issued(10), used(3), used(1)])
    assert_nil Pass.evolve.fold([])
  end

  def test_an_event_leaves_the_state_before_it_as_it_was
    before = Pass.new(rides_left: 10)

    assert_equal 7, Pass.evolve.apply(before, used(3)).rides_left
    assert_equal 10, before.rides_left
  end

  def test_a_fold_can_go_on_from_a_state
    assert_equal 4, Pass.evolve.fold([used(3)], from: Pass.new(rides_left: 7)).rides_left
  end

  def test_a_line_with_no_block_leaves_the_fields_as_they_are
    assert_equal Pass.new(rides_left: 10), Pass.evolve.fold([issued(10), PassFramed.new])
  end

  def test_an_event_the_table_does_not_name_raises
    [nil, Pass.new(rides_left: 1)].each do |state|
      error = assert_raises(Pinky::Violation) { Pass.evolve.apply(state, PassLost.new) }
      assert_match(/no line for .*PassLost.*^Next: /m, error.message)
    end
  end

  def test_any_event_before_the_creation_raises
    [used(1), PassFramed.new].each do |event|
      error = assert_raises(Pinky::Violation) { Pass.evolve.fold([event, issued(10)]) }
      assert_match(/before .*Pass was created/, error.message)
    end
  end

  def test_an_aggregate_is_created_once
    error = assert_raises(Pinky::Violation) { Pass.evolve.fold([issued(10), issued(10)]) }
    assert_match(/exists already/, error.message)
  end

  def test_an_aggregate_may_start_with_one_of_several_events
    kind = aggregate do
      evolve do
        creates(PassIssued) { |event| new(rides_left: event.rides) }
        creates(PassFramed) { |_event| new(rides_left: 0) }
      end
    end

    assert_equal [5, 0], [issued(5), PassFramed.new].map { |event| kind.evolve.fold([event]).rides_left }
  end

  def test_an_event_has_one_line
    assert_misdeclared { aggregate { evolve { on RidesUsed; on RidesUsed } } }
    assert_misdeclared { aggregate { evolve { creates(PassIssued) { nil }; on PassIssued } } }
  end

  def test_a_line_is_for_an_event
    [Pass, Pinky::Event, :rides_used, "RidesUsed"].each do |event|
      assert_misdeclared { aggregate { evolve { on event } } }
    end
  end

  def test_a_creation_makes_the_first_state
    assert_misdeclared { aggregate { evolve { creates PassIssued } } }
  end

  def test_evolve_gives_a_state_of_the_aggregate
    kind = aggregate { evolve { creates(PassIssued) { |event| event.rides } } }

    error = assert_raises(Pinky::Violation) { kind.evolve.fold([issued(3)]) }
    assert_match(/got 3/, error.message)
  end

  def test_a_fold_that_builds_a_bad_value_is_a_violation
    kind = aggregate { evolve { creates(PassIssued) { |event| new(rides_left: event.rides.to_s) } } }

    error = assert_raises(Pinky::Violation) { kind.evolve.fold([issued(3)]) }
    assert_match(/rides_left must be an integer.*^Next: /m, error.message)
  end

  def test_the_table_is_plain_data_in_declared_order
    assert_equal [[PassIssued, true], [RidesUsed, false], [PassFramed, false]],
                 Pass.evolve.lines.map { |line| [line.event, line.creation] }
  end

  def test_the_invariants_are_plain_data_in_declared_order
    first, second = Pass.invariants

    assert_equal "a pass never has fewer than zero rides left", first.sentence
    assert_equal [:not_enough_rides, "Buy more rides.", nil, nil], [first.refusal, first.next, first.accept, first.because]
    assert_equal [nil, nil, :searched, "an example"], [second.refusal, second.next, second.accept, second.because]
  end

  def test_an_invariant_is_judged_on_a_state
    rule = Pass.invariants.first

    assert rule.holds?(Pass.new(rides_left: 0))
    refute rule.holds?(Pass.new(rides_left: -1))
  end

  def test_a_rule_answers_true_or_false_and_nothing_else
    [-1, 0, nil, "yes"].each do |result|
      rule = aggregate { invariant("jobs are few") { |_| result } }.invariants.first

      error = assert_raises(Pinky::Violation) { rule.holds?(Pass.new(rides_left: 0)) }
      assert_match(/"jobs are few" gave #{Regexp.escape(result.inspect)}/, error.message)
    end
  end

  def test_a_state_that_breaks_an_invariant_can_be_folded
    # The operation that emits the event checks the rules. A fold never refuses a stored event.
    assert_equal(-1, Pass.evolve.fold([issued(1), used(2)]).rides_left)
  end

  def test_an_invariant_is_a_sentence_and_a_block
    assert_misdeclared { aggregate { invariant("no block") } }
    assert_misdeclared { aggregate { invariant(" ") { true } } }
    assert_misdeclared { aggregate { invariant(:rides) { true } } }
    assert_misdeclared { aggregate { 2.times { invariant("the same") { true } } } }
  end

  def test_a_refusal_code_belongs_to_the_app
    [:invalid_input, :not_found, "full"].each do |refusal|
      assert_misdeclared { aggregate { invariant("a rule", refusal:) { true } } }
    end
  end

  def test_a_next_step_goes_with_a_refusal
    assert_misdeclared { aggregate { invariant("a rule", next: "Buy more rides.") { true } } }
  end

  # A second value would always be nil (#278).
  def test_an_invariant_is_given_one_state
    [proc { |state, other| state && other }, proc { _1 && _2 }, proc { |state, *_rest, last| state && last }, ->(state, other) { state && other }].each do |block|
      error = assert_misdeclared { aggregate { invariant("two", &block) } }
      assert_match(/gives 1 value to the block of "two", which asks for more\.\nNext: write \{ \|state\| … \}\./, error.message)
    end
  end

  def test_an_invariant_s_other_values_may_have_a_sense_in_ruby
    state = Pass.new(rides_left: 4)
    [proc { |pass| pass.rides_left == 4 }, proc { _1.rides_left == 4 }, proc { |pass,| pass.rides_left == 4 }, proc { true },
     proc { |pass, most = 4| pass.rides_left == most }, proc { |most = 4, pass| pass.rides_left == most },
     proc { |pass, *others| pass.rides_left == 4 && others.empty? }, proc { |*all| all.first.rides_left == 4 },
     proc { |pass, most: 4| pass.rides_left == most }, proc { |pass; left| left = pass.rides_left; left == 4 },
     ->(pass, most = 4) { pass.rides_left == most }, :frozen?.to_proc].each do |block|
      rule = aggregate { invariant("one", &block) }.invariants.first
      assert rule.holds?(state), block.parameters.inspect
    end
  end

  # The reason of a lower level that nobody accepted would never be used (#278).
  def test_a_reason_goes_with_an_accepted_level
    declared = [->(**options) { aggregate { invariant("a rule", **options) { true } } },
                ->(**options) { Class.new(Pinky::Operation) { ensures("a rule", **options) { true } } },
                ->(**options) { Class.new(Pinky::Flow) { ensures("a rule", **options) { true } } },
                ->(**options) { aggregate { machine(:status, refusal: :no, **options) { nil } } }]
    declared.each do |declare|
      error = assert_misdeclared { declare.call(because: "digits") }
      assert_match(/(?:"a rule"|the machine status) has a because: but no accept: to go with it\.\nNext: add accept: /, error.message)
      assert declare.call(accept: :searched, because: "digits")
      assert declare.call
    end
  end

  def test_an_accepted_level_is_one_pinky_knows
    assert_misdeclared { aggregate { invariant("a rule", accept: :hoped, because: "…") { true } } }
  end

  def test_an_aggregate_does_not_inherit_from_another
    assert_misdeclared { Class.new(Pass) }
  end
  def test_a_state_does_not_keep_a_module_it_was_extended_with
    opened = Class.new(Pinky::Event)
    marked = Module.new
    kind = Class.new(Pinky::Aggregate) do
      field :size, Integer
      evolve { creates(opened) { |_| new(size: 1).dup.extend(marked) } }
    end
    state = kind.evolve.fold([opened.new])

    refute_kind_of marked, state
    assert_predicate state, :frozen?
  end

  def test_a_text_given_to_a_changed_copy_is_plain_too
    opened = Class.new(Pinky::Event)
    loud = Class.new(String) { def empty? = true }
    kind = Class.new(Pinky::Aggregate) do
      attr_writer :text
      field :text, String
      evolve { creates(opened) { |_| new(text: "a").dup.tap { |copy| copy.text = loud.new("abc") } } }
    end
    text = kind.evolve.fold([opened.new]).text

    assert_equal [String, "abc", false, true], [text.class, text, text.empty?, text.frozen?]
  end

  def test_an_event_or_a_state_with_a_text_that_is_not_utf8_is_a_violation
    opened = Class.new(Pinky::Event) { field :text, String }
    texts = ["ISO-8859-1", "Windows-1252", "Shift_JIS", "UTF-16LE"].map { |encoding| "abc".encode(encoding) }
    [*texts, "abc\xFF", "abc".dup.force_encoding("UTF-7")].each do |text|
      kind = Class.new(Pinky::Aggregate) do
        attr_writer :text
        field :text, String
        evolve { creates(opened) { |event| new(text: event.text).dup.tap { |copy| copy.text = text } } }
      end

      assert_match(/text must be UTF-8 text, .*\nNext: encode text as UTF-8 first/, assert_raises(Pinky::Violation) { opened.new(text:) }.message)
      assert_match(/text must be UTF-8 text, .*\nNext: encode text as UTF-8 first/, assert_raises(Pinky::Violation) { kind.evolve.fold([opened.new(text: "a")]) }.message)
      assert_raises(Pinky::Violation) { kind.new(text:) }
    end
    ["é".dup.freeze, "e".encode("US-ASCII")].each { |text| assert_equal text, opened.new(text:).text }
  end

  # A copy made by `dup` would run it after the limits were checked.
  def test_a_state_is_kept_as_it_was_checked
    opened = Class.new(Pinky::Event)
    kind = Class.new(Pinky::Aggregate) do
      field :size, Integer, min: 0
      evolve { creates(opened) { |_| new(size: 1) } }
      define_method(:initialize_copy) { |_| @size = -7 }
      define_singleton_method(:allocate) { super().tap { |blank| blank.instance_variable_set(:@note, 1) } }
    end
    state = kind.evolve.fold([opened.new])

    assert_equal [1, [:@size]], [state.size, state.instance_variables]
  end

  def test_evolve_gives_only_the_fields_and_each_one_fits
    opened = Class.new(Pinky::Event)
    [[->(copy) { copy.size = -1 }, /size must be at least 0, got -1/], [->(copy) { copy.size = nil }, /size must be an integer, got nil/],
     [->(copy) { copy.note = 1 }, /note isn't a field/], [->(copy) { copy.extend(Module.new { def vip? = true }) }, /methods of its own/]].each do |change, problem|
      kind = Class.new(Pinky::Aggregate) do
        attr_accessor :note
        field :size, Integer, min: 0
        attr_writer :size
        evolve { creates(opened) { |_| new(size: 1).dup.tap(&change) } }
      end
      error = assert_raises(Pinky::Violation) { kind.evolve.fold([opened.new]) }
      assert_match problem, error.message
      assert_match(/\nNext: end the block with new/, error.message)
    end
  end

  # What evolve knows of an aggregate's fields and machine follows what is declared, also after an event was applied.
  def test_a_field_and_a_machine_declared_after_the_first_event_count
    made = Class.new(Pinky::Event) { field :row, Integer }
    slot = Class.new(Pinky::Aggregate) do
      field :row, Integer
      evolve { creates(made) { |event| new(**fields.to_h { |field| [field.name, event.row] }) } }
    end
    seen = ->(state) { state.instance_variables.to_h { |name| [name, state.instance_variable_get(name)] } }

    assert_equal({ :@row => 1 }, seen.(slot.evolve.apply(nil, made.new(row: 1))))
    slot.field :height, Integer
    assert_equal({ :@row => 1, :@height => 1 }, seen.(slot.evolve.apply(nil, made.new(row: 1))))
    slot.machine(:status, refusal: :wrong) { on made, to: :open }
    assert_equal({ :@row => 1, :@height => 1, :@status => :open }, seen.(slot.evolve.apply(nil, made.new(row: 1))))
  end
end
