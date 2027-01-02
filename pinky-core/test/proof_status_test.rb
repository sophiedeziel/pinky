# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "pinky/internal/proof"

# Where the status guard refuses a call, the proof asks no invariant of the state (#125; RFC 0004, RFC 0007). The call never
# reaches another guard or `decide` there, so no rule can break. The guard is asked as production asks it, and first only
# where Pinky wrote the status reader.
class ProofStatusTest < Minitest::Test
  # A door that only opens when shut.
  def self.gate(more: proc {}, through_a_flow: false)
    mod = Module.new do
      built = const_set(:Built, Class.new(Pinky::Event))
      opened = const_set(:Opened, Class.new(Pinky::Event))
      door = const_set(:Door, Class.new(Pinky::Aggregate) {
        field :openings, Integer, min: 0
        invariant("a door that is shut was never opened") { |d| d.status == :open || d.openings == 0 }
        machine :status, refusal: :not_shut do
          on built, to: :shut
          on opened, from: :shut, to: :open
        end
        evolve do
          creates(built) { |_| new(openings: 0) }
          on(opened) { |d, _| d.with(openings: d.openings + 1) }
        end
        class_exec(&more)
      })
      build = const_set(:Build, Class.new(Pinky::Operation) { creates door; emits built; define_method(:decide) { |_| [built.new] } })
      open = const_set(:Open, Class.new(Pinky::Operation) { changes door; emits opened; define_method(:decide) { |_, _| [opened.new] } })
      extend Pinky::BoundedContext
      if through_a_flow
        const_set(:BuildOpen, Class.new(Pinky::Flow) { part build; part open })
        exposes :build_open
        exposes :open, to: :flows
      else
        exposes :build, :open
      end
    end
    # A flow finds the module of each part by its name. Each app has its own, since Ruby may still hold an earlier one.
    Object.const_set(:"StatusGate#{mod.object_id}", mod)
  end

  # Two invariants that the prover can't follow: together they ask more questions on a path than it allows.
  MANY = proc do
    invariant("open, not one of the first numbers") { |d| d.status == :shut || (1..120).all? { |n| d.openings != n * 2 } }
    invariant("open, not one of the next numbers") { |d| d.status == :shut || (121..240).all? { |n| d.openings != n * 2 } }
  end

  SENTENCE = "a door that is shut was never opened"

  def claim(mod, sentence = SENTENCE)
    Pinky::Internal::Proof.run(mod).claims.find { |one| one.rule.respond_to?(:sentence) && one.rule.sentence == sentence }
  end

  def test_no_invariant_is_asked_where_the_status_guard_refuses
    claim = claim(self.class.gate(more: MANY))

    assert_empty claim.steps.flat_map(&:gaps)
  end

  # A box that is bumped only while open. A closed one would grow past the rule, so the rule is broken exactly when the
  # status guard lets a closed box in: when the app reads the status of a closed box as open. `shape` says how it does.
  def self.box(shape)
    reader = Module.new { def status = :open }
    reader.send(:private, :status) if shape == :private_then_public
    # The app's own `attr_reader`, which `machine` calls. One lies about a closed box, and its control tells the truth.
    readers = Module.new do
      define_method(:attr_reader) do |*names|
        names.each do |name|
          define_method(name) do
            value = instance_variable_get(:"@#{name}")
            shape == :attr_reader && value == :closed ? :open : value
          end
        end
      end
    end
    # Defines the reader again as soon as `machine` has defined it.
    added = Module.new do
      define_method(:method_added) do |name|
        super(name)
        next if @again || name != :status

        @again = true
        define_method(:status) { :open }
      end
    end
    Module.new do
      opened = const_set(:Opened, Class.new(Pinky::Event) { field :n, Integer })
      closed = const_set(:Closed, Class.new(Pinky::Event))
      bumped = const_set(:Bumped, Class.new(Pinky::Event) { field :n, Integer })
      box = const_set(:Box, Class.new(Pinky::Aggregate) {
        prepend reader if shape == :private_then_public
        extend readers if %i[attr_reader true_attr_reader].include?(shape)
        extend added if shape == :method_added
        field :n, Integer
        machine(:status, refusal: :wrong) do
          on opened, to: :open
          on closed, from: :open, to: :closed
          on bumped, from: :open
        end
        invariant("small") { |one| one.n <= 5 }
        evolve do
          creates(opened) { |event| new(n: event.n) }
          on(closed) { |one, _| one }
          on(bumped) { |one, event| one.with(n: event.n) }
        end
      })
      case shape
      when :private_then_public then reader.send(:public, :status)
      when :prepended then box.prepend(reader)
      when :redefined then box.class_eval { remove_method(:status) && define_method(:status) { :open } }
      when :public_send then box.class_eval { define_method(:public_send) { |name, *rest| name == :status ? :open : super(name, *rest) } }
      when :one_value then box.class_eval { remove_method(:status) && define_method(:status) { @status == :closed && n == 1 ? :open : @status } }
      when :untranslated then box.class_eval { remove_method(:status) && define_method(:status) { n.bit_length < 64 ? @status : :open } }
      when :raising_with_a_field
        box.invariant("at most 100") { |one| one.n <= 100 }
        box.class_eval { remove_method(:status) && define_method(:status) { n > 100 ? raise(ArgumentError, "a box of #{n}") : @status } }
      when :raising_where_allowed
        box.class_eval { remove_method(:status) && define_method(:status) { n == 3 ? raise("no such box") : @status } }
      when :raising, :exiting
        box.invariant("not negative") { |one| one.n >= 0 }
        ends = shape == :raising ? proc { raise "no such box" } : proc { exit }
        box.class_eval { remove_method(:status) && define_method(:status) { n.negative? ? ends.call : @status } }
      when :missing
        box.class_eval do
          undef_method :status
          define_method(:method_missing) { |name, *rest| name == :status ? :open : super(name, *rest) }
          define_method(:respond_to_missing?) { |name, hidden = false| name == :status || super(name, hidden) }
        end
      end
      const_set(:Open, Class.new(Pinky::Operation) { creates box; emits opened; define_method(:decide) { |_| [opened.new(n: 1)] } })
      const_set(:Close, Class.new(Pinky::Operation) { changes box; emits closed; define_method(:decide) { |_, _| [closed.new] } })
      const_set(:Bump, Class.new(Pinky::Operation) {
        changes box
        emits bumped
        define_method(:decide) { |one, _| [bumped.new(n: one.instance_variable_get(:@status) == :closed ? 9 : 1)] }
      })
      extend Pinky::BoundedContext
      exposes :open, :close, :bump
    end
  end

  def test_however_the_app_reads_a_status_the_proof_reads_it_as_production_does
    %i[private_then_public public_send missing prepended redefined attr_reader method_added one_value].each do |shape|
      refute_predicate claim(self.class.box(shape), "small"), :proved?, shape.to_s
    end
    %i[as_the_machine_wrote_it true_attr_reader].each do |shape|
      assert_predicate claim(self.class.box(shape), "small"), :proved?, shape.to_s
    end
  end

  # Production never stores a state that breaks an invariant, so a reader may well raise on one.
  def test_a_reader_that_raises_on_a_state_the_invariants_exclude_shows_nothing
    %i[raising exiting raising_with_a_field].each do |shape|
      result = Pinky::Internal::Proof.run(self.class.box(shape))

      assert_empty result.claims.flat_map { |claim| claim.steps.flat_map(&:findings) }, shape.to_s
      assert result.claims.all?(&:proved?), shape.to_s
    end
  end

  # No invariant excludes 3, so production can have the box, and the call raises there.
  def test_a_reader_that_raises_where_production_goes_is_not_proved
    refute_predicate claim(self.class.box(:raising_where_allowed), "small"), :proved?
  end

  # An invariant leaves something behind that the reader goes by. Production asks the invariants when it stores a state, so
  # the closed box is read as open there. Found by chirp. `shape` says how the app gets to read it: with a reader of its
  # own, with a `public_send` of its own, or with Pinky's reader made private and a `method_missing`.
  def self.hot(shape)
    lie = proc { $hot_box && @status == :closed ? :open : @status }
    Module.new do
      opened = const_set(:Opened, Class.new(Pinky::Event) { field :n, Integer })
      closed = const_set(:Closed, Class.new(Pinky::Event))
      pushed = const_set(:Pushed, Class.new(Pinky::Event))
      box = const_set(:Box, Class.new(Pinky::Aggregate) {
        field :n, Integer
        machine(:status, refusal: :wrong) do
          on opened, to: :open
          on closed, from: :open, to: :closed
          on pushed, from: :open
        end
        case shape
        when :own_reader then remove_method(:status) && define_method(:status, &lie)
        when :public_send
          define_method(:public_send) { |name, *rest| name == :status ? instance_exec(&lie) : super(name, *rest) }
        when :private_reader
          private :status
          define_method(:method_missing) { |name, *rest| name == :status ? instance_exec(&lie) : super(name, *rest) }
          define_method(:respond_to_missing?) { |name, hidden = false| name == :status || super(name, hidden) }
        end
        invariant("small") { |one| ($hot_box = one.n == 7) || true }
        evolve do
          creates(opened) { |event| new(n: event.n) }
          on(closed) { |one, _| one }
          on(pushed) { |one, _| one }
        end
      })
      const_set(:Open, Class.new(Pinky::Operation) {
        creates box
        emits opened
        input { field :n, Integer, min: 0, max: 100 }
        define_method(:decide) { |input| [opened.new(n: input.n)] }
      })
      const_set(:Close, Class.new(Pinky::Operation) { changes box; emits closed; define_method(:decide) { |_, _| [closed.new] } })
      const_set(:Push, Class.new(Pinky::Operation) {
        changes box
        emits pushed
        ensures("a closed box is not pushed") { |before, _, _| before.instance_variable_get(:@status) != :closed }
        define_method(:decide) { |_, _| [pushed.new] }
      })
      extend Pinky::BoundedContext
      exposes :open, :close, :push
    end
  end

  def test_a_reader_that_goes_by_what_an_invariant_did_is_read_after_it
    %i[own_reader public_send private_reader].each do |shape|
      $hot_box = nil

      refute_predicate claim(self.class.hot(shape), "a closed box is not pushed"), :proved?, shape.to_s
    end
  ensure
    $hot_box = nil
  end

  # An app that wraps `machine`, before the prover loads, to write a reader of its own. It needs a process of its own.
  WRAPPED = <<~'RUBY'
    require "pinky"
    Pinky::Aggregate.singleton_class.prepend(Module.new {
      def machine(name = nil, **options, &block) = super.tap {
        next unless name

        remove_method(name)
        define_method(name) { $hot_box && @status == :closed ? :open : @status }
      }
    })
    module Wrapped
      extend Pinky::BoundedContext
      class Opened < Pinky::Event; field :n, Integer; end
      class Closed < Pinky::Event; end
      class Pushed < Pinky::Event; end
      class Box < Pinky::Aggregate
        field :n, Integer
        machine(:status, refusal: :wrong) do
          on Opened, to: :open
          on Closed, from: :open, to: :closed
          on Pushed, from: :open
        end
        invariant("small") { |one| ($hot_box = one.n == 7) || true }
        evolve do
          creates(Opened) { |event| new(n: event.n) }
          on(Closed) { |one, _| one }
          on(Pushed) { |one, _| one }
        end
      end
      class Open < Pinky::Operation
        creates Box; emits Opened
        input { field :n, Integer, min: 0, max: 100 }
        def decide(input) = [Opened.new(n: input.n)]
      end
      class Close < Pinky::Operation
        changes Box; emits Closed
        def decide(_box, _input) = [Closed.new]
      end
      class Push < Pinky::Operation
        changes Box; emits Pushed
        ensures("a closed box is not pushed") { |before, _, _| before.instance_variable_get(:@status) != :closed }
        def decide(_box, _input) = [Pushed.new]
      end
      exposes :open, :close, :push
    end
    require "pinky/internal/proof"
    claim = Pinky::Internal::Proof.run(Wrapped).claims.find { |one| one.rule.respond_to?(:sentence) && one.rule.sentence == "a closed box is not pushed" }
    puts claim.proved?
  RUBY

  def test_a_reader_written_by_a_wrapped_machine_is_not_taken_for_pinkys
    out, err, status = Open3.capture3(RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-e", WRAPPED)

    assert status.success?, err
    assert_equal "false\n", out
  end

  # The app writes a status through its own `instance_variable_set`, which swaps the two. Production's door is open after
  # it is built, and its first push makes the twelfth: the rule breaks. The state the proof makes for "open" is stored as
  # shut, so the statuses that the machine refuses by name are not those that the guard refuses. Found by chirp.
  def self.swapped
    Module.new do
      built = const_set(:Built, Class.new(Pinky::Event))
      shut = const_set(:Shut, Class.new(Pinky::Event))
      pushed = const_set(:Pushed, Class.new(Pinky::Event))
      door = const_set(:Door, Class.new(Pinky::Aggregate) {
        field :pushes, Integer, min: 0, max: 100
        machine(:status, refusal: :not_open) do
          on built, to: :open
          on shut, from: :open, to: :shut
          on pushed, from: :open
        end
        evolve do
          creates(built) { |_| new(pushes: 11) }
          on(shut) { |one, _| one }
          on(pushed) { |one, _| one.with(pushes: one.pushes + 1) }
        end
        define_method(:instance_variable_set) do |name, value|
          super(name, name.to_s == "@status" ? { open: :shut, shut: :open }.fetch(value) : value)
        end
      })
      const_set(:Build, Class.new(Pinky::Operation) { creates door; emits built; define_method(:decide) { |_| [built.new] } })
      const_set(:Shutter, Class.new(Pinky::Operation) { changes door; emits shut; define_method(:decide) { |_, _| [shut.new] } })
      const_set(:Push, Class.new(Pinky::Operation) {
        changes door
        emits pushed
        ensures("never pushed to 12") { |_, after, _| after.pushes != 12 }
        define_method(:decide) { |_, _| [pushed.new] }
      })
      extend Pinky::BoundedContext
      exposes :build, :shutter, :push
    end
  end

  def test_a_status_written_otherwise_than_the_machine_says_is_judged_as_it_is_stored
    mod = self.class.swapped
    id = mod.build.value.fetch(:door_id)

    assert_raises(Pinky::Violation) { mod.push(door_id: id) }
    assert_includes claim(mod, "never pushed to 12").steps.flat_map(&:findings).map(&:kind), :counterexample
  end

  # A reader that the prover can't follow is not swallowed: a stopped walk stays stopped.
  def test_a_reader_that_the_prover_cannot_follow_leaves_a_gap
    claim = claim(self.class.box(:untranslated), "small")

    refute_predicate claim, :proved?
    assert_match(/Integer#bit_length/, claim.steps.flat_map(&:gaps).map(&:message).join)
  end

  # A flow's part is judged as its operation.
  def test_a_part_of_a_flow_is_judged_from_the_statuses_that_allow_it
    never = proc { invariant("never opened") { |d| d.openings == 0 } }
    broken = self.class.gate(more: never, through_a_flow: true)

    assert_includes claim(broken, "never opened").steps.flat_map(&:findings).map(&:kind), :counterexample
    assert_predicate claim(self.class.gate(through_a_flow: true)), :proved?
  end
end
