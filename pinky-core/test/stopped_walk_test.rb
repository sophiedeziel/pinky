# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require "pinky/internal/proof"

# What comes after the place where a walk stops is never followed, and a file that it would load can change what another
# rule rests on. So no rule of the check reads proved then, as a gap of Pinky's (#236).
class StoppedWalkTest < Minitest::Test
  JOBS = Queue.new

  # A module with a rule that is proved, and what `more` adds to it.
  def app(&more)
    mod = Module.new { extend Pinky::BoundedContext }
    self.class.const_set(:"App#{mod.object_id}", mod)
    mod.module_eval do
      const_set(:Opened, Class.new(Pinky::Event) { field :n, Integer })
      box = const_set(:Box, Class.new(Pinky::Aggregate))
      opened = const_get(:Opened)
      box.field :n, Integer
      box.invariant("n is not negative") { |one| one.n >= 0 }
      box.evolve { creates(opened) { |event| new(n: event.n) } }
      open = const_set(:Open, Class.new(Pinky::Operation))
      open.creates box
      open.emits opened
      open.define_method(:decide) { |_input| [opened.new(n: 0)] }
    end
    mod.module_eval(&more) if more
    mod.exposes(*%i[open add touch].select { |name| mod.const_defined?(name.capitalize, false) })
    mod
  end

  # An aggregate of its own, whose operation the block completes.
  def self.folder(mod, rule: nil, accept: nil)
    filed = mod.const_set(:Filed, Class.new(Pinky::Event) { field :n, Integer })
    folder = mod.const_set(:Folder, Class.new(Pinky::Aggregate))
    folder.field :n, Integer
    folder.invariant(rule, accept:, because: accept && "it queues a job") { |one| one.n >= 0 } if rule
    folder.evolve { creates(filed) { |event| new(n: event.n) } }
    add = mod.const_set(:Add, Class.new(Pinky::Operation))
    add.creates folder
    add.emits filed
    add.input { field :k, Integer }
    yield add, filed
  end

  def stopping(rule: "filed is not negative", accept: :searched)
    app do
      StoppedWalkTest.folder(self, rule:, accept:) do |add, filed|
        add.define_method(:decide) do |input|
          JOBS << 1 if input.k == 77
          [filed.new(n: 0)]
        end
      end
    end
  end

  def levels(mod) = Pinky::Internal::Proof.run(mod).levels.rules.to_h { |rule| [rule.sentence, rule] }

  # chirp's: the stopped rule accepts what it reaches, so the check passed, with every other rule proved.
  def test_a_stopped_walk_takes_proved_from_every_other_rule_of_the_check
    result = Pinky::Internal::Proof.run(stopping)
    other, stopped = result.levels.rules.sort_by { |rule| rule.sentence == "filed is not negative" ? 1 : 0 }

    assert_equal %i[searched searched], [other.level, stopped.level]
    assert_match(/\ANot proved: Pinky stopped following the code at .*stopped_walk_test\.rb:\d+.*This is a gap in Pinky, or code/, other.reason)
    assert_match(/so the rule still passes: taking out what stops the proof there brings proved back\.\z/, other.reason)
    assert_predicate other, :pinkys
    assert_predicate result.levels, :pass?
    assert_nil result.levels.unsteady
    assert result.claims.none?(&:proved?)
  end

  # An app may read the levels itself, and not pass?. The stopped rule fails by itself, and the other still reads no
  # proved.
  def test_the_other_rules_read_searched_also_when_the_stopped_rule_fails
    result = Pinky::Internal::Proof.run(stopping(accept: nil))
    other, stopped = result.levels.rules.sort_by { |rule| rule.sentence == "filed is not negative" ? 1 : 0 }

    refute_predicate stopped, :pass?
    assert_predicate other, :pass?
    assert_equal :searched, other.level
    refute_predicate result.levels, :pass?
  end

  # It was proved without the search. Where the proof doesn't count, the search must have accepted the operation.
  def test_a_proved_rule_whose_operation_the_search_never_accepted_is_checked_at_runtime
    mod = stopping
    mod.const_get(:Open).requires("the number is 77", refusal: :no) { |input| input.k == 77 }
    mod.const_get(:Open).input { field :k, Integer }
    rule = levels(mod).fetch("n is not negative")

    assert_equal :runtime, rule.level
    refute_predicate rule, :pass?
  end

  def test_without_the_place_that_stops_the_rules_are_proved
    mod = app do
      StoppedWalkTest.folder(self, rule: "filed is not negative") do |add, filed|
        add.define_method(:decide) { |_input| [filed.new(n: 0)] }
      end
    end

    assert_equal %i[proved proved], levels(mod).values.map(&:level)
  end

  def test_a_rule_that_the_search_never_reached_is_checked_at_runtime
    mod = stopping
    shut = mod.const_set(:Shut, Class.new(Pinky::Aggregate))
    shut.field :n, Integer
    shut.invariant("shut is zero") { |one| one.n == 0 }
    closed = mod.const_set(:Closed, Class.new(Pinky::Event))
    shut.evolve { creates(closed) { new(n: 0) } }
    close = mod.const_set(:Close, Class.new(Pinky::Operation))
    close.creates shut
    close.emits closed
    close.input { field :k, Integer }
    close.requires("the number is 77", refusal: :no) { |input| input.k == 77 }
    close.define_method(:decide) { |_input| [closed.new] }
    mod.instance_variable_set(:@exposes, nil)
    mod.exposes :open, :add, :close
    rule = levels(mod).fetch("shut is zero")

    assert_equal :runtime, rule.level
    refute_predicate rule, :pass?
    assert_match(/Not proved: Pinky stopped following the code.*No run of the search created/m, rule.reason)
    refute_match(/still passes/, rule.reason)
  end

  # No rule is on the aggregate, so the induction never walks its operation: only the look for a guard that no call gets
  # past does, and what comes after the stop was followed by nothing else.
  def test_a_look_for_what_checks_nothing_that_stops_counts_when_the_proof_followed_no_such_operation
    mod = app do
      StoppedWalkTest.folder(self) do |add, filed|
        add.requires("a job is queued", refusal: :no) do |input|
          JOBS << 1 if input.k == 77
          true
        end
        add.define_method(:decide) { |_input| [filed.new(n: 0)] }
      end
    end

    assert_equal :searched, levels(mod).fetch("n is not negative").level
  end

  # A stop that no values take hides nothing.
  def test_a_stop_that_nothing_reaches_takes_nothing
    mod = app do
      StoppedWalkTest.folder(self, rule: "filed is not negative") do |add, filed|
        add.define_method(:decide) do |input|
          JOBS << 1 if input.k > 1 && input.k < 1
          [filed.new(n: 0)]
        end
      end
    end

    assert_equal %i[proved proved], levels(mod).values.map(&:level)
  end

  # The same look stops on a postcondition that the induction follows: it asks eql? of two texts that have nothing
  # to do with each other, which only that look gives it.
  def test_a_look_for_what_checks_nothing_that_stops_on_a_followed_operation_takes_nothing
    mod = app do
      named = const_set(:Named, Class.new(Pinky::Event) { field :name, String })
      tag = const_set(:Tag, Class.new(Pinky::Aggregate))
      tag.field :name, String
      tag.evolve { creates(named) { |event| new(name: event.name) } }
      add = const_set(:Add, Class.new(Pinky::Operation))
      add.creates tag
      add.emits named
      add.input { field :name, String }
      add.ensures("the tag has the name given") { |after, input| after.name.eql?(input.name) }
      add.define_method(:decide) { |input| [named.new(name: input.name)] }
    end

    assert_equal %i[proved proved], levels(mod).values.map(&:level)
  end

  # The look for a guard that keeps a rule has 5 seconds, and it is the only walk of a decide that no rule walks. A stop
  # that it noted when it was quick enough, and not on a loaded machine, would change the levels with the load.
  def test_a_level_is_the_same_whether_the_time_for_a_guard_runs_out_or_not
    mod = app do
      StoppedWalkTest.folder(self) do |add, filed|
        add.requires("the number is not 1000", refusal: :no) { |input| input.k != 1000 }
        add.define_method(:decide) do |input|
          JOBS << 1 if input.k >= 500
          [filed.new(n: 0)]
        end
      end
    end
    none, plenty = [0, 3600].map { |seconds| with_guard_seconds(seconds) { levels(mod).values.map(&:level) } }

    assert_equal none, plenty
  end

  def with_guard_seconds(seconds)
    vacuity = Pinky::Internal::Proof.const_get(:Vacuity)
    kept = vacuity::GUARD_SECONDS
    set = lambda do |value|
      vacuity.send(:remove_const, :GUARD_SECONDS)
      vacuity.const_set(:GUARD_SECONDS, value)
    end
    set.(seconds)
    begin
      yield
    ensure
      set.(kept)
    end
  end

  # storefront's: a number put into words doesn't stop the walk, and what follows raises for it, so that the rest is
  # never followed: a file by that number, or a table that calls what loads one.
  def test_an_error_after_a_number_was_put_into_words_is_a_stop
    { "path" => ->(k) { require "no_such_file_#{k}" }, "fetch" => ->(k) { {}.fetch("k#{k}") } }.each do |way, work|
      mod = app do
        StoppedWalkTest.folder(self, rule: "filed is not negative", accept: :searched) do |add, filed|
          add.define_method(:decide) do |input|
            work.call(input.k) if input.k == 77
            [filed.new(n: 0)]
          end
        end
      end
      other, = levels(mod).values_at("n is not negative")

      assert_equal :searched, other.level, way
      assert_match(/Pinky stopped following the code at .*stopped_walk_test\.rb/, other.reason, way)
    end
  end

  # The same from a state that the search never reaches, where plain Ruby raises too: the step has an unconfirmed finding
  # and no gap, so the check passes where the app accepts :searched.
  def test_an_error_beside_an_unconfirmed_finding_is_a_stop
    mod = app do
      moved = const_set(:Moved, Class.new(Pinky::Event) { field :n, Integer })
      StoppedWalkTest.folder(self, rule: "filed is not negative", accept: :searched) do |add, filed|
        add.define_method(:decide) { |_input| [filed.new(n: 0)] }
        folder = const_get(:Folder)
        folder.evolve { on(moved) { |one, event| one.with(n: event.n) } }
        tick = const_set(:Tick, Class.new(Pinky::Operation))
        tick.changes folder
        tick.emits moved
        tick.define_method(:decide) do |one, _input|
          {}.fetch("k#{one.n}") if one.n >= 50
          [moved.new(n: one.n)]
        end
      end
    end
    mod.instance_variable_set(:@exposes, nil)
    mod.exposes :open, :add, :tick
    result = Pinky::Internal::Proof.run(mod)
    other = result.levels.rules.find { |rule| rule.sentence == "n is not negative" }

    assert_includes result.claims.flat_map(&:steps).flat_map(&:findings).map(&:kind), :unconfirmed
    assert_equal :searched, other.level
  end

  # And in a look for what checks nothing, which alone walks a guard on an aggregate with no rules.
  def test_an_error_in_a_guard_that_no_rule_walks_is_a_stop
    mod = app do
      StoppedWalkTest.folder(self) do |add, filed|
        add.requires("the rate is there", refusal: :no) do |input|
          {}.fetch("k#{input.k}") if input.k == 77
          true
        end
        add.define_method(:decide) { |_input| [filed.new(n: 0)] }
      end
    end

    assert_equal :searched, levels(mod).fetch("n is not negative").level
  end

  def test_an_aggregate_with_its_own_way_of_being_made_is_named_as_the_reason
    mod = app do
      StoppedWalkTest.folder(self) do |add, filed|
        add.define_method(:decide) { |_input| [filed.new(n: 0)] }
        folder = const_get(:Folder)
        folder.invariant("filed is not negative") { |one| one.n >= 0 }
        folder.define_method(:initialize) { |**values| super(**values) }
        touched = const_set(:Touched, Class.new(Pinky::Event))
        folder.evolve { on(touched) { |one, _| one } }
        touch = const_set(:Touch, Class.new(Pinky::Operation))
        touch.changes folder
        touch.emits touched
        touch.define_method(:decide) { |_, _| [touched.new] }
      end
    end

    assert_match(/\ANot proved: .*::Folder has its own initialize, so the prover/, levels(mod).fetch("n is not negative").reason)
  end

  # storefront's (#261): the look for what checks nothing gives the limits to the solver, not to the code, so that past one
  # the input raises for it with the unknown number in words. No call gives such a number.
  def test_a_limit_of_an_input_is_no_stop
    { both: { min: 0, max: 100 }, min: { min: 0 }, max: { max: 100 } }.each do |which, limits|
      mod = app do
        StoppedWalkTest.folder(self) do |add, filed|
          add.input { field :size, Integer, **limits }
          add.requires("the size is not 5", refusal: :no) { |input| input.size != 5 }
          add.define_method(:decide) { |_input| [filed.new(n: 0)] }
        end
      end

      assert_equal :proved, levels(mod).fetch("n is not negative").level, which
    end
  end

  # A guard that stops only for a number past a limit of the state: no state has it.
  def test_a_stop_that_only_a_number_past_a_limit_reaches_takes_nothing
    assert_equal :proved, levels(stopping_at_state(11)).fetch("n is not negative").level
  end

  def test_a_stop_that_a_number_at_a_limit_reaches_is_still_one
    [0, 10].each do |number|
      assert_equal :searched, levels(stopping_at_state(number)).fetch("n is not negative").level, number
    end
  end

  # An operation on an aggregate with no rules, whose guard stops for one number of its state, which has limits.
  def stopping_at_state(number)
    app do
      added = const_set(:Added, Class.new(Pinky::Event))
      touched = const_set(:Touched, Class.new(Pinky::Event))
      tally = const_set(:Tally, Class.new(Pinky::Aggregate))
      tally.field :count, Integer, min: 0, max: 10
      tally.evolve do
        creates(added) { new(count: 0) }
        on(touched) { |one, _| one }
      end
      add = const_set(:Add, Class.new(Pinky::Operation))
      add.creates tally
      add.emits added
      add.define_method(:decide) { |_| [added.new] }
      touch = const_set(:Touch, Class.new(Pinky::Operation))
      touch.changes tally
      touch.emits touched
      touch.requires("it is queued", refusal: :no) do |one, _|
        JOBS << 1 if one.count == number
        true
      end
      touch.define_method(:decide) { |_, _| [touched.new] }
    end
  end

  def test_a_stop_in_one_check_says_nothing_about_another
    stopping = stopping()
    other = app

    assert_equal %i[searched searched], levels(stopping).values.map(&:level)
    assert_equal [:proved], levels(other).values.map(&:level)
  end
end
