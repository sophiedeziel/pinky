# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/proof"
require_relative "support/claims"

# What the proof and the levels know of one aggregate, status, guard, field or part is never used for another. Each app here
# has two of a kind, since an app with one can't tell a mixed-up key. Each test has a twin, which gets the other answer.
class KeptApartTest < Minitest::Test
  include Claims

  # An app with these events, where the block declares the rest.
  def app(*exposes, events:, &declare)
    Module.new do
      extend Pinky::Module
      made = events.to_h { |name, fields| [name, const_set(name, Class.new(Pinky::Event) { fields.each { |field| field(*field) } })] }
      define_singleton_method(:an_aggregate) { |name, &body| const_set(name, Class.new(Pinky::Aggregate, &body)) }
      define_singleton_method(:an_operation) { |name, &body| const_set(name, Class.new(Pinky::Operation, &body)) }
      instance_exec(**made.transform_keys { |name| name.to_s.downcase.to_sym }, &declare)
      exposes(*exposes)
    end
  end

  def levels(mod) = Pinky::Internal::Proof.run(mod).levels
  def level_of(levels, sentence) = levels.rules.find { |rule| rule.sentence == sentence }.level
  def vacuous(mod, what) = levels(mod).vacuous.select { |found| found.what == what }

  # The prover can't follow "short once closed" in the status closed, and can in open. "At most 1000" breaks from closed.
  def statuses(guard)
    app(:make, :close, :add, events: { Made: [], Closed: [], Added: [] }) do |made:, closed:, added:|
      thing = an_aggregate(:Thing) do
        field :n, Integer
        machine(:status, refusal: :wrong_status) { on made, to: :open; on closed, from: :open, to: :closed; on added, from: :closed }
        invariant("short once closed") { |t| t.status == :open || t.n.bit_length < 64 }
        invariant("at most 1000") { |t| t.n <= 1000 }
        evolve { creates(made) { |_| new(n: 0) }; on closed; on(added) { |t, _| t.with(n: t.n + 1) } }
      end
      an_operation(:Make) { creates thing; emits made; define_method(:decide) { |_| [made.new] } }
      an_operation(:Close) { changes thing; emits closed; define_method(:decide) { |_, _| [closed.new] } }
      an_operation(:Add) do
        changes thing
        emits added
        requires("there is room", refusal: :full, &guard)
        define_method(:decide) { |_, _| [added.new] }
      end
    end
  end

  def test_what_is_assumed_in_one_status_is_never_used_in_another
    broken, kept = [proc { true }, proc { |t, _| t.n < 1000 }].map { |guard| claim(statuses(guard), "at most 1000") }

    assert_equal [:unconfirmed], findings(broken).map(&:kind)
    assert_predicate kept, :proved?
  end

  # A thing is taken from only once it is live, and a run gets there.
  def test_a_state_reached_in_one_status_is_never_taken_for_one_in_another
    broken, kept = [proc { true }, proc { |t, i| i.by <= t.n + 50 }].map do |guard|
      mod = app(:make, :start, :take, events: { Made: [], Started: [], Taken: [[:by, Integer]] }) do |made:, started:, taken:|
        thing = an_aggregate(:Thing) do
          field :n, Integer
          machine(:status, refusal: :wrong_status) { on made, to: :draft; on started, from: :draft, to: :live; on taken, from: :live }
          invariant("at least -50") { |t| t.n >= -50 }
          evolve { creates(made) { |_| new(n: 0) }; on started; on(taken) { |t, event| t.with(n: t.n - event.by) } }
        end
        an_operation(:Make) { creates thing; emits made; define_method(:decide) { |_| [made.new] } }
        an_operation(:Start) { changes thing; emits started; define_method(:decide) { |_, _| [started.new] } }
        an_operation(:Take) do
          changes thing
          emits taken
          input { field :by, Integer, min: 1 }
          requires("there is enough", refusal: :too_much, &guard)
          define_method(:decide) { |_, input| [taken.new(by: input.by)] }
        end
      end
      claim(mod, "at least -50")
    end

    assert_equal [[:counterexample, :live]], findings(broken).map { |finding| [finding.kind, finding.state.status] }
    assert_predicate kept, :proved?
  end

  # In the first app, the machine stops the second event of Start. The invariant holds all the same.
  def test_a_step_that_breaks_the_machine_never_lowers_an_invariant_that_holds
    broken, kept = [%i[started renamed], %i[started]].map do |decided|
      levels(app(:make, :start, events: { Made: [], Started: [], Renamed: [] }) do |**events|
        made, started, renamed = events.values_at(:made, :started, :renamed)
        thing = an_aggregate(:Thing) do
          field :n, Integer
          machine(:status, refusal: :wrong_status) { on made, to: :draft; on started, from: :draft, to: :live; on renamed, from: :draft }
          invariant("never negative") { |t| t.n >= 0 }
          evolve { creates(made) { |_| new(n: 0) }; on started; on renamed }
        end
        an_operation(:Make) { creates thing; emits made; define_method(:decide) { |_| [made.new] } }
        an_operation(:Start) { changes thing; emits started, renamed; define_method(:decide) { |_, _| events.values_at(*decided).map(&:new) } }
      end)
    end

    assert_equal [%i[proved runtime], %i[proved proved]],
                 [broken, kept].map { |found| ["never negative", "the machine status"].map { |sentence| level_of(found, sentence) } }
  end

  # The prover can't follow Bump's guard, so only the search shows that the fourth step fails, from n = 2 and from no other
  # state of that run (found by storefront). With the twin's guard, no step fails.
  def test_a_run_that_fails_is_judged_from_the_state_before_its_last_step
    failing, sound = [8, 2].map do |bits|
      mod = app(:make, :bump, events: { Made: [], Bumped: [] }) do |made:, bumped:|
        counter = an_aggregate(:Counter) do
          field :n, Integer, min: 0, max: 2
          invariant("not negative", accept: :runtime, because: "it is only a trial") { |c| c.n >= 0 }
          evolve { creates(made) { |_| new(n: 0) }; on(bumped) { |c, _| c.with(n: c.n + 1) } }
        end
        an_operation(:Make) { creates counter; emits made; define_method(:decide) { |_| [made.new] } }
        an_operation(:Bump) do
          changes counter
          emits bumped
          requires("few bits", refusal: :big) { |c, _| c.n.bit_length < bits }
          define_method(:decide) { |_, _| [bumped.new] }
        end
      end
      Pinky::Internal::Proof.run(mod)
    end

    assert_past_from_two failing, sound
  end

  # The fourth step takes n past its limit, so it is told of the operation and of no rule, from the state it started in.
  def assert_past_from_two(failing, sound)
    past = failing.claims.select { |claim| claim.rule.is_a?(Pinky::Internal::Proof::Limit) }

    assert_equal [[:past_limit, 2]], past.flat_map { |claim| findings(claim) }.map { |found| [found.kind, found.state.n] }
    assert_empty findings(failing.claims.first)
    assert_empty sound.claims.flat_map { |claim| findings(claim) }
    assert_equal [false, true], [failing, sound].map { |result| result.levels.pass? }
  end

  # A flow makes two counters, of 0 and of `second`. Only a bump from 2 fails, and only the search shows it, as above.
  def self.pair(second)
    Module.new do
      made = const_set(:Made, Class.new(Pinky::Event) { field :n, Integer })
      bumped = const_set(:Bumped, Class.new(Pinky::Event))
      counter = const_set(:Counter, Class.new(Pinky::Aggregate) {
        field :n, Integer, min: 0, max: 2
        invariant("not negative", accept: :runtime, because: "it is only a trial") { |c| c.n >= 0 }
        evolve { creates(made) { |event| new(n: event.n) }; on(bumped) { |c, _| c.with(n: c.n == 2 ? 3 : c.n) } }
      })
      low, high = { Low: 0, High: second }.map do |name, n|
        const_set(name, Class.new(Pinky::Operation) { creates counter; emits made; define_method(:decide) { |_| [made.new(n:)] } })
      end
      const_set(:Bump, Class.new(Pinky::Operation) {
        changes counter
        emits bumped
        requires("few bits", refusal: :big) { |c, _| c.n.bit_length < 8 }
        define_method(:decide) { |_, _| [bumped.new] }
      })
      const_set(:Both, Class.new(Pinky::Flow) { part low, counter_id: :low_id; part high, counter_id: :high_id })
      extend Pinky::Module
      exposes :both, :bump
      exposes :low, :high, to: :flows
    end
  end
  PairThatFails = pair(2)
  PairThatHolds = pair(1)

  def test_a_run_that_fails_is_judged_from_the_state_of_the_aggregate_that_failed
    failing, sound = [PairThatFails, PairThatHolds].map { |mod| Pinky::Internal::Proof.run(mod) }

    assert_past_from_two failing, sound
  end

  # Only another aggregate is ever created.
  def test_the_creation_of_one_aggregate_never_stands_for_that_of_another
    lost, made = [false, true].map do |created|
      mod = app(:make, :touch, events: { Made: [], Touched: [] }) do |made:, touched:|
        other = an_aggregate(:Other) { field :n, Integer; evolve { creates(made) { |_| new(n: 0) } } }
        thing = an_aggregate(:Thing) do
          field :n, Integer
          invariant("never negative") { |t| t.n >= 0 }
          evolve { creates(made) { |_| new(n: 0) }; on(touched) { |t, _| t } }
        end
        an_operation(:Make) { creates other; emits made; define_method(:decide) { |_| [made.new] } }
        an_operation(:MakeThing) { creates thing; emits made; define_method(:decide) { |_| [made.new] } } if created
        an_operation(:Touch) { changes thing; emits touched; define_method(:decide) { |_, _| [touched.new] } }
      end
      claim(mod, "never negative")
    end

    refute_predicate lost, :proved?
    assert_predicate made, :proved?
  end

  # The rule is about the title, and the operation asks about the name first.
  def texts(rule, name:, title:)
    mod = app(:write, events: { Written: [[:name, String], [:title, String]] }) do |written:|
      note = an_aggregate(:Note) do
        field :name, String
        field :title, String
        invariant("the title is right", &rule)
        evolve { creates(written) { |event| new(name: event.name, title: event.title) } }
      end
      an_operation(:Write) do
        creates note
        emits written
        input { field :name, String; field :title, String }
        requires("the name is right", refusal: :name, &name)
        requires("the title is allowed", refusal: :title, &title)
        define_method(:decide) { |input| [written.new(name: input.name, title: input.title)] }
      end
    end
    claim(mod, "the title is right")
  end

  def test_the_text_of_one_field_is_never_made_for_another
    {
      "the length" => [proc { |n| n.title.length <= 10 }, proc { |i| i.name.length <= 3 }, proc { |i| i.title.length <= 10 }],
      "the characters" => [proc { |n| n.title != "inbox" }, proc { |i| i.name == "Ada" }, proc { |i| i.title != "inbox" }]
    }.each do |what, (rule, name, title)|
      assert_equal [:counterexample], findings(texts(rule, name:, title: proc { true })).map(&:kind), what
      assert_predicate texts(rule, name:, title:), :proved?, what
    end
  end

  # The other part refuses what breaks the rule, so a run made for it shows nothing. Two states allow two runs.
  module Pages
    extend Pinky::Module
    exposes :both

    class Written < Pinky::Event
      field :text, String
    end

    class Tag < Pinky::Aggregate
      field :text, String
      evolve { creates(Written) { |event| new(text: event.text) } }
    end

    class Note < Pinky::Aggregate
      field :text, String
      invariant("a note is short") { |note| note.text.length <= 5 }
      invariant("a note is any text") { |note| note.text.length <= 5 || note.text.length > 5 }
      evolve { creates(Written) { |event| new(text: event.text) } }
    end

    class WriteTag < Pinky::Operation
      creates Tag
      emits Written
      input { field :text, String }
      requires("the tag is short", refusal: :too_long) { |input| input.text.length <= 3 }
      def decide(input) = [Written.new(text: input.text)]
    end

    class WriteNote < Pinky::Operation
      creates Note
      emits Written
      input { field :text, String }
      def decide(input) = [Written.new(text: input.text)]
    end

    class Both < Pinky::Flow
      part WriteTag
      part WriteNote, text: :body
    end
  end

  def test_a_run_through_a_flow_gives_its_input_to_the_part_that_breaks_the_rule
    broken, kept = claims(Pages, bounds: Pinky::Internal::Search::BOUNDS.with(states: 2))

    assert_equal [:counterexample], findings(broken).map(&:kind)
    assert_predicate kept, :proved?
  end

  # No state keeps both "over 5" and "under 3", which are of the second aggregate, or of the second only once it is closed.
  def test_invariants_that_contradict_each_other_are_found_beside_a_sound_aggregate
    found = levels(app(:make, :make_odd, events: { Made: [] }) do |made:|
      fine = an_aggregate(:Fine) { field :n, Integer; invariant("fine") { |f| f.n >= 0 }; evolve { creates(made) { |_| new(n: 0) } } }
      odd = an_aggregate(:Odd) do
        field :n, Integer
        invariant("over 5") { |o| o.n > 5 }
        invariant("under 3") { |o| o.n < 3 }
        evolve { creates(made) { |_| new(n: 0) } }
      end
      an_operation(:Make) { creates fine; emits made; define_method(:decide) { |_| [made.new] } }
      an_operation(:MakeOdd) { creates odd; emits made; define_method(:decide) { |_| [made.new] } }
    end)

    assert_equal %i[proved runtime], ["fine", "under 3"].map { |sentence| level_of(found, sentence) }
    assert_equal %w[Odd], found.vacuous.select { |one| one.what == :contradictory }.map { |one| one.on.name.split("::").last }
  end

  # The prover follows "short once closed" in open alone. Left out of what it assumes in closed, it hides no contradiction.
  def test_invariants_that_contradict_each_other_are_found_in_every_status
    odd, fine = [3, 9].map do |limit|
      levels(app(:make, :close, events: { Made: [], Closed: [] }) do |made:, closed:|
        thing = an_aggregate(:Thing) do
          field :n, Integer
          machine(:status, refusal: :wrong_status) { on made, to: :open; on closed, from: :open, to: :closed }
          invariant("short once closed") { |t| t.status == :open || t.n.bit_length < 64 }
          invariant("over 5") { |t| t.n > 5 }
          invariant("under the limit") { |t| t.n < limit }
          evolve { creates(made) { |_| new(n: limit - 1) }; on closed }
        end
        an_operation(:Make) { creates thing; emits made; define_method(:decide) { |_| [made.new] } }
        an_operation(:Close) { changes thing; emits closed; define_method(:decide) { |_, _| [closed.new] } }
      end)
    end

    assert_equal %i[runtime proved], [odd, fine].map { |found| level_of(found, "under the limit") }
  end

  # A rule that is true whatever the state is kept when a guard refuses with its code, and only a guard of its own aggregate.
  def test_a_guard_of_one_aggregate_never_justifies_the_rule_of_another
    other, own = %i[Other Thing].map do |guarded|
      found = levels(app(:make, :make_other, events: { Made: [[:n, Integer]] }) do |made:|
        thing = an_aggregate(:Thing) do
          field :n, Integer, min: 0
          invariant("never negative", refusal: :low) { |t| t.n >= 0 }
          evolve { creates(made) { |event| new(n: event.n) } }
        end
        other = an_aggregate(:Other) { field :n, Integer; evolve { creates(made) { |event| new(n: event.n) } } }
        { Make: [thing, :Thing], MakeOther: [other, :Other] }.each do |name, (made_one, kind)|
          an_operation(name) do
            creates made_one
            emits made
            input { field :n, Integer }
            requires("not too low", refusal: :low) { |input| input.n >= 0 } if kind == guarded
            define_method(:decide) { |input| [made.new(n: input.n.abs)] }
          end
        end
      end)
      level_of(found, "never negative")
    end

    assert_equal %i[runtime proved], [other, own]
  end

  # The only creation of the thing never passes its guard, and the other aggregate is created.
  def test_an_aggregate_that_nothing_can_create_proves_nothing_beside_one_that_is_created
    unborn, born = [false, true].map do |passes|
      level_of(levels(app(:make, :make_other, events: { Made: [] }) do |made:|
        thing = an_aggregate(:Thing) { field :n, Integer; invariant("never negative") { |t| t.n >= 0 }; evolve { creates(made) { |_| new(n: 0) } } }
        other = an_aggregate(:Other) { field :n, Integer; evolve { creates(made) { |_| new(n: 0) } } }
        an_operation(:Make) { creates thing; emits made; requires("it may", refusal: :no) { |_| passes }; define_method(:decide) { |_| [made.new] } }
        an_operation(:MakeOther) { creates other; emits made; define_method(:decide) { |_| [made.new] } }
      end), "never negative")
    end

    assert_equal %i[runtime proved], [unborn, born]
  end

  # A flow makes a Tag and then a Thing, and its own rule raises. The run ended there, so it says nothing of the Thing's rule.
  # The prover can't follow that rule, so it rests on the search alone.
  module Parcels
    extend Pinky::Module
    exposes :make, :both, :other

    class Made < Pinky::Event
      field :n, Integer
    end

    class Tag < Pinky::Aggregate
      field :n, Integer
      evolve { creates(Made) { |event| new(n: event.n) } }
    end

    class Thing < Pinky::Aggregate
      field :n, Integer
      invariant("short", accept: :searched, because: "it is only a trial") { |thing| thing.n.bit_length < 200 }
      evolve { creates(Made) { |event| new(n: event.n) } }
    end

    class Apart < Pinky::Aggregate
      field :n, Integer
      invariant("short too", accept: :searched, because: "it is only a trial") { |apart| apart.n.bit_length < 200 }
      evolve { creates(Made) { |event| new(n: event.n) } }
    end

    { Make: Thing, MakeTag: Tag, Other: Apart }.each do |name, kind|
      const_set(name, Class.new(Pinky::Operation) {
        creates kind
        emits Made
        input { field :n, Integer, min: 0, max: 1 }
        define_method(:decide) { |input| [Made.new(n: input.n)] }
      })
    end
    exposes :make_tag, to: :flows

    class Both < Pinky::Flow
      part MakeTag, n: :tag
      part Make
      ensures("it is told") { |_before, _after, input| input.n == 1 ? raise("boom") : true }
    end
  end

  def test_an_error_in_a_flow_counts_against_the_aggregates_of_its_parts_alone
    rules = levels(Parcels).rules.select { |rule| rule.sentence.start_with?("short") }

    assert_equal [["short", :runtime, false], ["short too", :searched, true]], rules.map { |rule| [rule.sentence, rule.level, rule.pass?] }.sort
  end

  # Both have a status closed, and only the door is ever closed.
  def test_a_status_that_one_aggregate_reached_is_still_never_reached_for_another
    mod = app(:make, :make_gate, :close, events: { Made: [], Closed: [] }) do |made:, closed:|
      door, gate = %i[Door Gate].map do |name|
        an_aggregate(name) do
          field :n, Integer
          machine(:status, refusal: :closed) { on made, to: :open; on closed, from: :open, to: :closed }
          evolve { creates(made) { |_| new(n: 0) }; on closed }
        end
      end
      an_operation(:Make) { creates door; emits made; define_method(:decide) { |_| [made.new] } }
      an_operation(:MakeGate) { creates gate; emits made; define_method(:decide) { |_| [made.new] } }
      an_operation(:Close) { changes door; emits closed; define_method(:decide) { |_, _| [closed.new] } }
    end

    assert_equal [["Gate", :closed]], vacuous(mod, :never_reached).map { |found| [found.on.name.split("::").last, found.subject] }
  end

  # The first guard refuses 0, and the second refuses nothing.
  def test_a_guard_that_never_refuses_is_found_beside_one_that_does
    mod = app(:make, events: { Made: [[:n, Integer]] }) do |made:|
      thing = an_aggregate(:Thing) { field :n, Integer; evolve { creates(made) { |event| new(n: event.n) } } }
      an_operation(:Make) do
        creates thing
        emits made
        input { field :n, Integer }
        requires("not zero", refusal: :zero) { |input| input.n != 0 }
        requires("any number", refusal: :never) { |input| input.n == input.n }
        define_method(:decide) { |input| [made.new(n: input.n)] }
      end
    end

    assert_equal ["any number"], vacuous(mod, :never_refuses).map { |found| found.subject.sentence }
  end
end
