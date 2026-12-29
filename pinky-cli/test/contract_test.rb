# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky-cli"
require "pinky/internal/proof"

# The contract file: what it records, when it is written, and reading it back (#27; RFC 0008, "The contract file"; RFC
# 0012, "In the contract"; RFC 0016, "The ratchet" and "Constants and limits, without a spec").
class ContractTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SUPPORT = File.expand_path("support", __dir__)
  RUBY = [RbConfig.ruby, "-w", "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze
  Internal = Pinky::Internal
  Contract = Internal::Contract
  BOUNDS = Internal::Search::BOUNDS.with(steps: 2, per_kind: 1)

  # A shop whose flow looks a quote up, then places an order. `rate` are the names that the look-up answers, `most` the
  # limit of the units, and `rule` what every order must keep.
  def self.shop(rate: [], most: 10, level: {}, rule: proc { |order| order.units >= 1 })
    Module.new do
      quoted = const_set(:Quoted, Class.new(Pinky::Event) { field :rate, Integer })
      placed = const_set(:Placed, Class.new(Pinky::Event) { field :units, Integer; field :rate, Integer })
      quote = const_set(:Quote, Class.new(Pinky::Aggregate) {
        field :rate, Integer
        field :merchant, Integer
        evolve { creates(quoted) { |event| new(rate: event.rate, merchant: 1) } }
      })
      order = const_set(:Order, Class.new(Pinky::Aggregate) {
        field :units, Integer
        field :rate, Integer
        invariant("an order has units", **level, &rule)
        evolve { creates(placed) { |event| new(units: event.units, rate: event.rate) } }
      })
      const_set(:MakeQuote, Class.new(Pinky::Operation) {
        creates quote
        emits quoted
        define_method(:decide) { |_input| [quoted.new(rate: 7)] }
      })
      const_set(:Lookup, Class.new(Pinky::Operation) { reads quote; answers :merchant, *rate })
      const_set(:Place, Class.new(Pinky::Operation) {
        creates order
        emits placed
        input { field :units, Integer, min: 1, max: most; field :rate, Integer, min: 0, max: 9 }
        define_method(:decide) { |input| [placed.new(units: input.units, rate: input.rate)] }
      })
      lookup, place = const_get(:Lookup), const_get(:Place)
      const_set(:Checkout, Class.new(Pinky::Flow) { part lookup; part place })
      extend Pinky::Module
      exposes :make_quote, :checkout
      exposes :lookup, :place, to: :flows
    end
  end

  # A counter that no run within the bounds takes to its limit: every rule is proved, and only the overflow says no.
  def self.limited_tally
    Module.new do
      made = const_set(:Made, Class.new(Pinky::Event))
      added = const_set(:Added, Class.new(Pinky::Event))
      tally = const_set(:Tally, Class.new(Pinky::Aggregate) {
        field :count, Integer, min: 0, max: 1000
        invariant("the count is never negative") { |one| one.count >= 0 }
        evolve do
          creates(made) { |_| new(count: 0) }
          on(added) { |one, _| one.with(count: one.count + 1) }
        end
      })
      const_set(:Make, Class.new(Pinky::Operation) { creates tally; emits made; define_method(:decide) { |_| [made.new] } })
      const_set(:Add, Class.new(Pinky::Operation) { changes tally; emits added; define_method(:decide) { |_, _| [added.new] } })
      extend Pinky::Module
      exposes :make, :add
    end
  end

  LimitedTally = limited_tally

  # A flow whose first part gives a rate of at most `most`, and whose second takes one of 0 to 30. The rate comes from
  # an event, from an aggregate's field, or from a method of the aggregate.
  def self.rates(from, most)
    Module.new do
      set = const_set(:Set, Class.new(Pinky::Event) { field :rate, Integer, min: 0, max: most })
      placed = const_set(:Placed, Class.new(Pinky::Event))
      region = const_set(:Region, Class.new(Pinky::Aggregate) {
        field :rate, Integer, min: 0, max: most
        define_method(:computed) { rate }
        evolve { creates(set) { |event| new(rate: event.rate) } }
      })
      order = const_set(:Order, Class.new(Pinky::Aggregate) { evolve { creates(placed) { |_| new } } })
      open = const_set(:Open, Class.new(Pinky::Operation) {
        creates region
        emits set
        answers :rate
        input { field :asked, Integer, min: 0, max: most }
        define_method(:decide) { |input| [set.new(rate: input.asked)] }
      })
      read = const_set(:Look, Class.new(Pinky::Operation) { reads region; from == :method ? answers(computed: Integer) : answers(:rate) })
      place = const_set(:Place, Class.new(Pinky::Operation) {
        creates order
        emits placed
        input { field :rate, Integer, min: 0, max: 30 }
        define_method(:decide) { |_input| [placed.new] }
      })
      const_set(:Checkout, Class.new(Pinky::Flow) do
        if from == :event then part open
        elsif from == :method then part read, computed: :rate
        else part read
        end
        part place
      end)
      extend Pinky::Module
      exposes :open, :checkout
      exposes :look, :place, to: :flows
    end
  end

  RATES = %i[event field method].product([20, 30, 50]).to_h { |from, most| [[from, most], const_set("Rates#{from.capitalize}#{most}", rates(from, most))] }

  # An operation with the guards of `names`, in that order. Two of them refuse with one code.
  GUARDS = { small: [:over, proc { |input| input.n <= 10 }], tiny: [:units, proc { |input| input.n <= 5 }], not_three: [:over, proc { |input| input.n != 3 }] }.freeze

  def self.guarded(names)
    Module.new do
      made = const_set(:Made, Class.new(Pinky::Event))
      thing = const_set(:Thing, Class.new(Pinky::Aggregate) { evolve { creates(made) { |_| new } } })
      const_set(:Make, Class.new(Pinky::Operation) {
        creates thing
        emits made
        input { field :n, Integer }
        names.each { |name| requires(name.name, refusal: GUARDS[name].first, &GUARDS[name].last) }
        define_method(:decide) { |_input| [made.new] }
      })
      extend Pinky::Module
      exposes :make
    end
  end

  OverUnitsOver = guarded(%i[small tiny not_three])
  UnitsOverOver = guarded(%i[tiny small not_three])
  OverUnitsOverTurned = guarded(%i[not_three tiny small])
  OverOverUnits = guarded(%i[small not_three tiny])
  OverOverUnitsTurned = guarded(%i[not_three small tiny])
  OverUnits = guarded(%i[small tiny])

  # A flow of `parts`. Each kind is built empty. `Take` and `Fill` refuse one that is, with one code, `Rate` reads and
  # `Note` and `Stamp` only create.
  def self.flowing(parts)
    Module.new do
      built = const_set(:Built, Class.new(Pinky::Event))
      used = const_set(:Used, Class.new(Pinky::Event))
      %i[Shelf Region].each do |name|
        kind = const_set(name, Class.new(Pinky::Aggregate) {
          field :left, Integer
          evolve { creates(built) { |_| new(left: 0) }; on(used) }
        })
        const_set("Build#{name}", Class.new(Pinky::Operation) { creates kind; emits built; define_method(:decide) { |_input| [built.new] } })
        const_set({ Shelf: :Take, Region: :Fill }[name], Class.new(Pinky::Operation) {
          changes kind
          emits used
          requires("there is some left", refusal: :empty) { |one, _| one.left > 0 }
          define_method(:decide) { |_, _| [used.new] }
        })
      end
      region, shelf = const_get(:Region), const_get(:Shelf)
      const_set(:Rate, Class.new(Pinky::Operation) { reads region; answers :left })
      const_set(:Note, Class.new(Pinky::Operation) { creates shelf; emits built; define_method(:decide) { |_input| [built.new] } })
      const_set(:Stamp, Class.new(Pinky::Operation) { creates region; emits built; define_method(:decide) { |_input| [built.new] } })
      all = parts.map { |name| const_get(name) }
      const_set(:Run, Class.new(Pinky::Flow) { all.each { |one| part one } })
      extend Pinky::Module
      exposes :build_shelf, :build_region, :run
    end
  end

  TakeRate, RateTake, TakeFill, FillTake, NoteStamp, StampNote =
    [%i[Take Rate], %i[Rate Take], %i[Take Fill], %i[Fill Take], %i[Note Stamp], %i[Stamp Note]].map { |parts| flowing(parts) }

  # A part that isn't exposed takes a rate of at most `inner`, and a share of at most `share`, from one that answers at
  # most `source`.
  def self.inner(source, inner, share = 100)
    Module.new do
      set = const_set(:Set, Class.new(Pinky::Event) { field :rate, Integer, min: 0, max: source; field :share, Integer, min: 0, max: source })
      placed = const_set(:Placed, Class.new(Pinky::Event))
      region = const_set(:Region, Class.new(Pinky::Aggregate) {
        field :rate, Integer, min: 0, max: source
        field :share, Integer, min: 0, max: source
        evolve { creates(set) { |event| new(rate: event.rate, share: event.share) } }
      })
      order = const_set(:Order, Class.new(Pinky::Aggregate) { evolve { creates(placed) { |_| new } } })
      const_set(:Open, Class.new(Pinky::Operation) {
        creates region
        emits set
        input { field :rate, Integer, min: 0, max: source }
        define_method(:decide) { |input| [set.new(rate: input.rate, share: input.rate)] }
      })
      look = const_set(:Look, Class.new(Pinky::Operation) { reads region; answers :rate, :share })
      place = const_set(:Place, Class.new(Pinky::Operation) {
        creates order
        emits placed
        input { field :rate, Integer, min: 0, max: inner; field :share, Integer, min: 0, max: share }
        define_method(:decide) { |_input| [placed.new] }
      })
      const_set(:Checkout, Class.new(Pinky::Flow) { part look; part place })
      extend Pinky::Module
      exposes :open, :checkout
    end
  end

  From50To30, From50To20, From10To30, From10To20, From50To30And40 = [[50, 30], [50, 20], [10, 30], [10, 20], [50, 30, 40]].map { |limits| inner(*limits) }

  # An aggregate of a module inside another one, which breaks no rule.
  module Nesting
    extend Pinky::Module
    exposes :grow

    class Grown < Pinky::Event; end
    module Inner
      class Tree < Pinky::Aggregate
        field :height, Integer
        invariant("a tree has a height") { |tree| tree.height >= 0 }
        evolve { creates(Grown) { |_| new(height: 1) } }
      end
    end

    class Grow < Pinky::Operation
      creates Inner::Tree
      emits Grown
      def decide(_input) = [Grown.new]
    end
  end

  Shop = shop
  ShopThatAnswersTheRate = shop(rate: [:rate])
  ShopOfTwo = shop(most: 2)
  ShopOfTwenty = shop(most: 20)
  ShopThatSettles = shop(level: { accept: :searched, because: "it is only a trial" }, rule: proc { |order| order.units >= 1 && order.units.bit_length < 64 })
  ShopThatIsUnfollowed = shop(rule: proc { |order| order.units >= 1 && order.units.bit_length < 64 })

  # A note that is only created, with a revision of 1. The steps of these rules are proved, and only a sample can show that
  # one is false: "0" does for the first rule, and nothing does for the second.
  def self.note(level: { accept: :searched, because: "it is only a trial" }, &rule)
    Module.new do
      written = const_set(:Written, Class.new(Pinky::Event))
      note = const_set(:Note, Class.new(Pinky::Aggregate) {
        field :revision, Integer
        invariant("the note is numbered", **level, &rule)
        evolve { creates(written) { |_| new(revision: 1) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) { creates note; emits written; define_method(:decide) { |_input| [written.new] } })
      extend Pinky::Module
      exposes :write
    end
  end

  NoteThatIsNumbered = note { |note| note.revision.to_s != "0" }
  NoteThatNothingBreaks = note { |note| note.revision.to_s.length > 0 }
  NoteThatAcceptsNothing = note(level: {}) { |note| note.revision.to_s != "0" }

  # A counter that starts at 1, and that each bump changes by `by`. Z3 is asked whether it stays above 0. `guard` is Bump's,
  # with the invariant's code, and `ensured` its postcondition.
  def self.counter(by:, level: {}, guard: nil, ensured: nil, ensured_level: { accept: :runtime, because: "it is only a trial" })
    Module.new do
      started = const_set(:Started, Class.new(Pinky::Event))
      bumped = const_set(:Bumped, Class.new(Pinky::Event))
      counter = const_set(:Counter, Class.new(Pinky::Aggregate) {
        field :count, Integer
        invariant("a counter is above 0", refusal: :too_low, **level) { |one| one.count > 0 }
        evolve do
          creates(started) { |_| new(count: 1) }
          on(bumped) { |one, _| one.with(count: one.count + by) }
        end
      })
      const_set(:Start, Class.new(Pinky::Operation) { creates counter; emits started; define_method(:decide) { |_input| [started.new] } })
      const_set(:Bump, Class.new(Pinky::Operation) {
        changes counter
        emits bumped
        requires("it may be bumped", refusal: :too_low, next: "Start another.", &guard) if guard
        ensures("the count changes", **ensured_level, &ensured) if ensured
        define_method(:decide) { |_counter, _input| [bumped.new] }
      })
      extend Pinky::Module
      exposes :start, :bump
    end
  end

  Counting = counter(by: 1)
  CountingThatSettles = counter(by: 1, level: { accept: :searched, because: "it is only a trial" })
  # No counter is below 0, so no call gets past the guard, and the postcondition holds of nothing.
  CountingThatNeverBumps = counter(by: -5, guard: proc { |one, _| one.count < 0 }, ensured: proc { |before, after, _| after.count < before.count })
  # The same, with a guard that isn't pure.
  CountingThatWaits = counter(by: -5, guard: proc { |one, _| Thread.pass; one.count < 0 }, ensured: proc { |before, after, _| after.count < before.count })
  # No run gets a counter above 5. The step is proved, and only a sample can show that the postcondition may be false.
  CountingThatIsNeverHigh = counter(by: -5, guard: proc { |one, _| one.count > 5 }, ensured_level: {},
                                    ensured: proc { |before, after, _| after.count == before.count - 5 || after.count.bit_length < 0 })

  # Constants of every sort, one in a class inside, one with another name for a module, and one that isn't recorded.
  module Printers
    extend Pinky::Module

    HOTEND_CAP_C = 500
    NAME = "é\n"
    RATIO = Rational(1, 3)
    BEDS = [1, "two"].freeze
    CODES = %i[pla petg].freeze
    NOWHERE = Object.new
    SAME = Printers

    module Sizes
      MOST = 8
    end

    class Printer < Pinky::Aggregate
      WIDTH = 2
    end
  end

  # A door that is shut only while it is open.
  module Doors
    extend Pinky::Module
    exposes :build, :shut

    class Built < Pinky::Event; end
    class Closed < Pinky::Event; end

    class Door < Pinky::Aggregate
      machine :status, refusal: :wrong_status do
        on Built, to: :open
        on Closed, from: :open, to: :shut, refusal: :shut_already
      end

      evolve do
        creates(Built) { |_| new }
        on Closed
      end
    end

    class Build < Pinky::Operation
      creates Door
      emits Built
      def decide(_input) = [Built.new]
    end

    class Shut < Pinky::Operation
      changes Door
      emits Closed
      def decide(_door, _input) = [Closed.new]
    end
  end

  # Bookmarks name a door by a plain id, which may be of another kind. `Twice` paints the door of a bookmark two times,
  # and `Fresh` one that it builds.
  module Paints
    extend Pinky::Module
    exposes :keep, :build, :twice, :again, :fresh
    exposes :follow, :paint, to: :flows

    class Kept < Pinky::Event
      field :door_id, Pinky::Id
    end
    class Built < Pinky::Event; end
    class Painted < Pinky::Event; end

    class Bookmark < Pinky::Aggregate
      field :door_id, Pinky::Id
      evolve { creates(Kept) { |event| new(door_id: event.door_id) } }
    end

    class Door < Pinky::Aggregate
      field :coats, Integer
      invariant("a door has at most three coats", refusal: :too_thick) { |door| door.coats <= 3 }
      evolve do
        creates(Built) { |_| new(coats: 0) }
        on(Painted) { |door, _| door.with(coats: door.coats + 1) }
      end
    end

    class Keep < Pinky::Operation
      creates Bookmark
      emits Kept
      input { field :door_id, Pinky::Id }
      def decide(input) = [Kept.new(door_id: input.door_id)]
    end

    class Build < Pinky::Operation
      creates Door
      emits Built
      def decide(_input) = [Built.new]
    end

    class Follow < Pinky::Operation
      reads Bookmark
      answers :door_id
    end

    class Paint < Pinky::Operation
      changes Door
      emits Painted
      requires("there is room for a coat", refusal: :too_thick) { |door, _input| door.coats < 3 }
      def decide(_door, _input) = [Painted.new]
    end

    class Twice < Pinky::Flow
      part Follow
      part Paint
      part Paint
    end

    class Again < Pinky::Flow
      part Paint
      part Paint
    end

    class Fresh < Pinky::Flow
      part Build
      part Paint
      part Paint
    end
  end

  def check(mod, bounds: BOUNDS, solver: {})
    search = Internal::Search.run(mod, bounds:)
    Contract::Check.new(modules: [mod], search:, proof: Internal::Proof.run(mod, bounds:, levels: search, solver:))
  end

  def contract(mod, before: {}, **) = Contract.write([check(mod, **)], before:).fetch(mod.name)

  # How long Pinky tries a rule, for as long as the block runs.
  def with_guard_seconds(seconds)
    vacuity = Internal::Proof::Vacuity
    usual = vacuity.send(:remove_const, :GUARD_SECONDS)
    vacuity.const_set(:GUARD_SECONDS, seconds)
    yield
  ensure
    vacuity.send(:remove_const, :GUARD_SECONDS)
    vacuity.const_set(:GUARD_SECONDS, usual)
  end

  # Z3's time runs out on the question of this number, for as long as the block runs, without waiting for it.
  def unanswered(number, count: -> {})
    solver = Internal::Prover::Solver
    usual = solver.instance_method(:answer_to)
    asked = 0
    solver.send(:remove_method, :answer_to)
    solver.define_method(:answer_to) do |*question|
      count.call
      raise Timeout::Error if (asked += 1) == number

      usual.bind_call(self, *question)
    end
    yield
  ensure
    solver.send(:remove_method, :answer_to)
    solver.define_method(:answer_to, usual)
    solver.send(:private, :answer_to)
  end

  # The check of `mod` once for each walk that the prover makes, with the block run at the start of that one.
  def on_each_walk(mod, &disturb)
    walks = 0
    on_walks(->(_watch) { walks += 1 }) { check(mod) }
    assert_operator walks, :>, 5
    found = (1..walks).map do |number|
      walk = 0
      on_walks(->(watch) { disturb.call(watch) if (walk += 1) == number }) { check(mod) }
    end
    found.each { |one| assert_raises(Contract::NotPassed) { Contract.write([one]) } if one.proof.levels.unsteady }
  end

  def on_walks(first)
    watch = Internal::Prover::Watch
    usual = watch.instance_method(:over)
    watch.send(:remove_method, :over)
    watch.define_method(:over) { |walk, &code| usual.bind_call(self, walk) { first.call(self); code.call } }
    yield
  ensure
    watch.send(:remove_method, :over)
    watch.define_method(:over, usual)
  end

  # Before any walk, since code that starts a thread is stopped on every run.
  def another_thread = @others = Thread.new { loop { (@asked.call; @asked = nil) if @asked; sleep 0.001 } }

  # Runs the block in that thread, and goes on once it is done. It waits without a call, since the prover sees each one.
  def meanwhile(&block)
    @asked = block
    nil while @asked
  end

  def teardown = @others&.kill&.join

  # The level of the postcondition, and why another run may give another.
  def outcome(check) = [check.proof.levels.rules.find { |rule| rule.sentence == "the count changes" }.level, check.proof.levels.unsteady&.reason]
  def refusal(check) = assert_raises(Contract::NotPassed) { Contract.write([check]) }.message

  def call(contract, name) = contract.calls.find { |call| call.name == name }
  def input(contract, called, name) = call(contract, called).inputs.find { |input| input.name == name }

  # The ferry company of support/, with the rule that its guard on a name needs, and without it.
  def ferry(folder, whole: true)
    FileUtils.cp_r("#{SUPPORT}/ferry/.", folder)
    return folder unless whole

    file = "#{folder}/app/crossings/aggregates/sailing.rb"
    text = File.read(file)
    machine = "    machine :status"
    assert_includes text, machine
    File.write(file, text.sub(machine, "    invariant(\"a sailing has a name\", refusal: :no_name) { |sailing| !sailing.name.empty? }\n\n#{machine}"))
    folder
  end

  # Each contract of the app in `folder`, written in a Ruby of its own.
  def written(folder, environment = {})
    out, err, status = Open3.capture3(environment, *RUBY, "-rpinky-cli", "-rpinky/internal/proof", "-e", <<~RUBY, folder)
      i = Pinky::Internal
      modules = i::Layout.new(ARGV[0]).load
      bounds = i::Search::BOUNDS.with(steps: 3)
      search = i::Search.run(*modules, bounds:)
      check = i::Contract::Check.new(modules:, search:, proof: i::Proof.run(*modules, bounds:, levels: search))
      print Marshal.dump(i::Contract.write([check]).transform_values(&:to_s))
    RUBY
    [status.success? ? Marshal.load(out) : nil, err]
  end

  def test_a_field_that_can_pass_its_limit_writes_no_contract
    error = assert_raises(Contract::NotPassed) { contract(LimitedTally) }

    assert_match(/\AA field can pass its limit, so no contract is written: .*takes count past its limit.*\nNext: /m, error.message)
  end

  def test_the_contract_of_an_app_to_the_byte_from_two_processes_and_two_folders
    Dir.mktmpdir do |one|
      Dir.mktmpdir("another place") do |two|
        first, err = written(ferry(one))
        assert_empty err
        second, = written(ferry(two), { "LC_ALL" => "C", "TZ" => "Asia/Tokyo", "HOME" => two })

        assert_equal first, second
        assert_equal %w[Crossings Passes], first.keys.sort
        assert_equal File.binread("#{SUPPORT}/crossings.contract.json"), first.fetch("Crossings").b
        refute_includes first.values.join, one
      end
    end
  end

  def test_an_app_with_a_finding_gets_no_contract
    Dir.mktmpdir do |folder|
      contracts, err = written(ferry(folder, whole: false))

      assert_nil contracts
      assert_match(/no contract is written: refused with :no_name/, err)
      assert_match(/\nNext: if this guard protects a rule/, err)
    end
  end

  def test_a_rule_below_its_level_gets_no_contract_and_one_the_app_accepts_does
    error = assert_raises(Contract::NotPassed) { contract(ShopThatIsUnfollowed) }
    assert_match(/A rule of .*Order doesn't pass, so no contract is written: an order has units/, error.message)
    assert_match(/^Next: .+\z/, error.message)

    rule = contract(ShopThatSettles).rules.first
    assert_equal ["Order", "invariant", "searched", "searched", "it is only a trial"], [rule.on, rule.kind, rule.level, rule.accept, rule.because]
    assert_equal ["proved", nil], contract(Shop).rules.first.then { |proved| [proved.level, proved.accept] }
  end

  # #218: the same code gave `proved` on a quiet machine and `searched` on a busy one. With no seconds at all the time
  # always runs out, and with 600 it never does, however busy the machine is.
  def test_a_rule_whose_time_ran_out_gets_no_contract_whatever_the_app_accepts
    { NoteThatIsNumbered => "proved", NoteThatNothingBreaks => "searched" }.each do |mod, level|
      error = assert_raises(Contract::NotPassed) { with_guard_seconds(0) { contract(mod) } }
      assert_match(/\AThe time to try a rule of #{mod}::Note ran out, so no contract is written: the note is numbered\n/, error.message)
      assert_match(/^Next: run the check again .* make the rule quicker, .+\z/, error.message)

      rule = with_guard_seconds(600) { contract(mod) }.rules.first
      assert_equal [level, "searched"], [rule.level, rule.accept]
    end
  end

  # The prover can't follow this rule, so it is searched on any machine.
  def test_a_rule_that_is_searched_for_another_reason_gets_a_contract_with_no_time_left
    assert_equal contract(ShopThatSettles), with_guard_seconds(0) { contract(ShopThatSettles) }
    assert_equal "searched", contract(ShopThatSettles).rules.first.level
  end

  # `accept: :searched` would only lead to the other refusal.
  def test_a_rule_whose_time_ran_out_and_that_does_not_pass_is_not_told_to_accept_it
    message = assert_raises(Contract::NotPassed) { with_guard_seconds(0) { contract(NoteThatAcceptsNothing) } }.message

    assert_match(/doesn't pass.*ran past the 0 seconds.*\nNext: make the rule quicker, or write it/m, message)
    refute_match(/accept:/, message)
  end

  UNSTEADY = "A level may be too low or too high, so no contract is written: "
  UNANSWERED = /\A#{UNSTEADY}Z3 took more than .+ seconds\.\nNext: run the check again when the machine is less busy\.\z/

  # #218: Z3's clock is the other one that a busy machine can run out.
  def test_a_check_in_which_z3_does_not_answer_in_time_gets_no_contract
    Dir.mktmpdir do |folder|
      silent = "#{folder}/z3"
      File.write(silent, "#!/bin/sh\nexec sleep 60\n", perm: 0o755)
      late = check(CountingThatSettles, solver: { command: silent, timeout: 0.1 })
      assert_equal "Z3 took more than 0.1 seconds", late.proof.levels.unsteady.reason
      assert_match(UNANSWERED, assert_raises(Contract::NotPassed) { Contract.write([late]) }.message)

      # A rule that doesn't pass comes first, and isn't told to accept a level that gives no contract.
      failed = assert_raises(Contract::NotPassed) { contract(Counting, solver: { command: silent, timeout: 0.1 }) }.message
      assert_match(/doesn't pass.*Z3 took more than 0\.1 seconds.*\nNext: run the check again when the machine is less busy\.\z/m, failed)
    end
    assert_nil check(CountingThatSettles).proof.levels.unsteady
    assert_equal "proved", contract(CountingThatSettles).rules.first.level
  end

  # Z3 counts its own work, so it stops at the same question on every machine.
  def test_a_check_in_which_z3_reaches_its_limit_of_work_gets_a_contract
    stopped = check(CountingThatSettles, solver: { max_work: 1 })

    assert_match(/Z3 reached its limit of 1 units of work/, stopped.proof.levels.rules.first.reason)
    assert_equal "searched", Contract.write([stopped]).values.first.rules.first.level
  end

  # Whichever question it is. One of them would have shown that no call gets past the guard, so without its answer the
  # rule reads as proved, which is more than it is.
  def test_a_level_that_an_unanswered_question_raises_gets_no_contract
    level = ->(check) { check.proof.levels.rules.find { |rule| rule.sentence == "the count changes" }.level }
    asked = 0
    whole = unanswered(nil, count: -> { asked += 1 }) { check(CountingThatNeverBumps) }
    assert_equal :runtime, level[whole]
    assert_equal "runtime", Contract.write([whole]).values.first.rules.find { |rule| rule.on == "Bump" }.level

    late = (1..asked).map { |number| unanswered(number) { check(CountingThatNeverBumps) } }
    late.each { |one| assert_raises(Contract::NotPassed) { Contract.write([one]) } }
    raised = late.find { |one| level[one] == :proved }
    assert raised, "no unanswered question raised the level"
    assert raised.proof.levels.pass?
    assert_match(UNANSWERED, assert_raises(Contract::NotPassed) { Contract.write([raised]) }.message)
  end

  # The prover stops code that waits for more than 5 seconds. Here one walk at a time is late, however fast the machine is.
  def test_a_check_in_which_a_walk_waits_too_long_gets_no_contract
    late = ->(watch) { watch.instance_variable_set(:@deadline, 0.0) }
    assert_equal [:runtime, nil], outcome(check(CountingThatWaits))
    found = on_each_walk(CountingThatWaits, &late)

    raised = found.find { |one| outcome(one).first == :proved }
    assert raised, "no late walk raised the level"
    assert raised.proof.levels.pass?
    assert_match(/\A#{UNSTEADY}the prover stopped following the code at .+contract_test\.rb:\d+: it waited for more than 5 seconds.*\nNext: take it out: .+ are pure\.\z/, refusal(raised))
    # Its twin never waits, so no clock is looked at.
    on_each_walk(CountingThatNeverBumps, &late).each { |one| assert_equal [:runtime, nil], outcome(one) }
  end

  # The rules are pure, and a thread of the app does something at the same time.
  def test_a_check_in_which_another_thread_ends_a_walk_gets_no_contract
    another_thread
    known = { 7 => 1 }.compare_by_identity
    found = on_each_walk(CountingThatNeverBumps) { meanwhile { known.key?(7) } }

    raised = found.find { |one| outcome(one).first == :proved }
    assert raised, "no walk that ended raised the level"
    assert_match(/\A#{UNSTEADY}the prover stopped following the code at .+: while the code runs, another thread .* by identity\.\nNext: don't run that thread during the check/, refusal(raised))
    on_each_walk(CountingThatNeverBumps) { meanwhile { { 7 => 1 }.key?(7) } }.each { |one| assert_equal [:runtime, nil], outcome(one) }
  end

  # Accepting a lower level would only lead to the other refusal.
  def test_a_rule_that_fails_by_chance_is_not_told_to_accept_a_lower_level
    late = with_guard_seconds(0) { check(CountingThatIsNeverHigh) }
    assert_match(/doesn't pass.*No run of the search accepted .*Bump.*\nNext: change the code so that the rule reaches its level\.\z/m, refusal(late))

    # The same rule with a reason that no clock gave.
    guarantee = late.proof.levels.rules.map { |rule| rule.with(out_of_time: false) }
    steady = late.with(proof: late.proof.with(levels: late.proof.levels.with(rules: guarantee)))
    assert_match(/, or accept a lower one beside the rule\.\z/, refusal(steady))
  end

  def test_a_level_that_this_version_does_not_know_never_passes
    known = check(Shop)
    levels = known.proof.levels
    unknown = known.with(proof: known.proof.with(levels: levels.with(rules: levels.rules.map { |rule| rule.with(level: :blessed) })))

    assert_match(/:blessed, a level this version of Pinky doesn't know.*\nNext: /, assert_raises(Contract::NotPassed) { Contract.write([unknown]) }.message)
  end

  def test_levels_that_rest_on_another_search_are_refused
    wider = Internal::Search.run(Shop, bounds: BOUNDS.with(steps: 3))

    assert_match(/another search.*\nNext: /, assert_raises(ArgumentError) { Contract.write([check(Shop).with(search: wider)]) }.message)
  end

  # RFC 0017: everything else about the two searches is the same, so only `values` tells them apart.
  def test_levels_that_rest_on_a_search_of_other_values_are_refused
    limits = BOUNDS.with(values: :field_limits)
    levels = check(Shop, bounds: limits)
    samples = levels.search.with(bounds: BOUNDS)

    assert_match(/another search.*\nNext: /, assert_raises(ArgumentError) { Contract.write([levels.with(search: samples)]) }.message)
    assert_equal "field_limits", contract(Shop, bounds: limits).search.values
  end

  def test_the_bounds_and_the_steps_covered_of_a_search_that_stopped
    whole = contract(Shop).search
    assert_equal [2, 1, 200_000, "field_limits_and_samples", true, 2], whole.deconstruct_keys(nil).values

    stopped = contract(Doors, bounds: BOUNDS.with(steps: 3, states: 2)).search
    assert_equal [2, false], [stopped.states, stopped.exhausted]
    assert_operator stopped.steps_covered, :<, 3
  end

  def test_an_operation_lists_its_own_id_among_its_inputs_and_the_status_it_needs
    shut = call(contract(Doors), "shut")

    assert_equal [["door_id", "Pinky::Id", "ContractTest::Doors::Door"]], shut.inputs.map { |input| [input.name, input.type, input.of] }
    assert_equal %w[invalid_input not_found shut_already], shut.refusals
    assert_equal [["the door's status allows it", ["open"]]], shut.guards.map { |guard| [guard.sentence, guard.statuses] }
    assert_equal %w[invalid_input], call(contract(Doors), "build").refusals
  end

  # #149: the caller's `rate` is used, until the look-up answers one.
  def test_a_flow_says_where_each_input_of_its_parts_comes_from
    before, after = [Shop, ShopThatAnswersTheRate].map { |mod| call(contract(mod), "checkout") }
    rate = ->(flow) { flow.parts.last.takes.find { |taken| taken.name == "rate" } }

    assert_equal ["caller", "rate", nil, nil], rate[before].deconstruct_keys(%i[from input part answer]).values
    assert_equal ["ContractTest::ShopThatAnswersTheRate::Lookup", nil, 1, "rate"], rate[after].deconstruct_keys(%i[from input part answer]).values
    assert_equal [%w[quote_id units rate], %w[quote_id units]], [before, after].map { |flow| flow.inputs.map(&:name) }
    # The rate it answers has no limit, and the part's has: so the part may refuse it.
    assert_equal [%w[invalid_input not_found], %w[invalid_input not_found invalid_input]], [before, after].map(&:refusals)
  end

  # RFC 0019: a part that changes an aggregate acts on the id it is given, and only one that creates gives a new one.
  def test_an_id_that_a_part_changes_keeps_the_place_it_came_from
    contract = contract(Paints)
    source = ->(name) { call(contract, name).parts.last.takes.map { |taken| [taken.from.split("::").last, taken.input || [taken.part, taken.answer]] } }

    assert_equal [["caller", "door_id"]], source["again"]
    assert_equal [["Follow", [1, "door_id"]]], source["twice"]
    assert_equal [["Build", [1, "door_id"]]], source["fresh"]
  end

  # The codes of a flow are those of real calls, in the order they are judged, with none that can't happen.
  def test_the_refusals_of_a_flow_are_what_real_calls_answer
    contract = contract(Paints)
    refusals = ->(name) { call(contract, name).refusals.map(&:to_sym) }
    # From another store, so neither is found in this one.
    door, bookmark = Pinky.from_empty { Paints.build.value[:door_id].then { |id| [id, Paints.keep(door_id: id).value[:bookmark_id]] } }

    Pinky.from_empty do
      own = Paints.build.value[:door_id]
      kept = ->(id) { Paints.keep(door_id: id).value[:bookmark_id] }
      code = ->(answer) { answer.refusal&.code }

      assert_equal [:invalid_input, :not_found, nil], [Paints.again(door_id: 1), Paints.again(door_id: door), Paints.again(door_id: own)].map(&code)
      # The second coat finds the door that the first one found.
      assert_equal :too_thick, Paints.again(door_id: own).refusal.code
      assert_equal %i[invalid_input not_found too_thick too_thick], refusals["again"]
      # What isn't an id, a bookmark that isn't found, one of a bookmark, one of a door that isn't found, and one of a door.
      calls = [1, bookmark, kept[kept[own]], kept[door], kept[Paints.build.value[:door_id]]].map { |id| Paints.twice(bookmark_id: id) }
      assert_equal [:invalid_input, :not_found, :invalid_input, :not_found, nil], calls.map(&code)
      assert_equal %i[invalid_input not_found invalid_input not_found too_thick too_thick], refusals["twice"]
      assert_predicate Paints.fresh, :ok?
      assert_equal %i[invalid_input too_thick too_thick], refusals["fresh"]
    end
  end

  # A value that was kept within the part's limits can't be refused for them, and one that wasn't can.
  def test_a_part_refuses_an_answer_only_when_its_source_can_go_past_the_part_s_limits
    RATES.each do |(from, most), mod|
      code = Pinky.from_empty do
        given = from == :event ? { asked: most } : { region_id: mod.open(asked: most).value[:region_id] }
        mod.checkout(**given).refusal&.code
      end
      listed = call(contract(mod), "checkout").refusals
      found = from == :event ? [] : ["not_found"]

      assert_equal [*(:invalid_input if most > 30)], [*code], mod.name
      # No limit is known of what a method computes, so the code is listed whatever the method gives.
      assert_equal ["invalid_input", *found, *("invalid_input" if most > 30 || from == :method)], listed, mod.name
    end
  end

  # The day a part can refuse what an earlier one answers, the comparison says so.
  def test_a_source_that_goes_past_the_limits_of_a_later_part_breaks
    %i[event field].each do |from|
      before, after = [30, 50].map { |most| RATES.fetch([from, most]) }
      text = contract(after).to_s.gsub("#{after.name}::", "#{before.name}::").sub("\"#{after.name}\"", "\"#{before.name}\"")
      changes = Contract::Comparison.new(contract(before), Contract.read(text, before.name)).changes

      assert_includes changes.select { |change| change.kind == :breaking }.map(&:message).join("\n"), "can now refuse with :invalid_input at more points", from
    end
  end

  # The kinds of change from one module's contract to another's, as if it were the same module at a later time. A finding
  # stops neither: these modules are only about what a call is refused with.
  def compared(before, after)
    was, now = [before, after].map { |mod| Contract::Declared.new(mod, check(mod), nil).contract }
    text = now.to_s.gsub("#{after.name}::", "#{before.name}::").sub("\"#{after.name}\"", "\"#{before.name}\"")
    Contract::Comparison.new(was, Contract.read(text, before.name)).changes
  end

  def codes(*modules, &call) = modules.map { |mod| Pinky.from_empty { call.call(mod).refusal&.code } }
  def breaking?(changes) = changes.any? { |change| change.kind == :breaking }

  # A call that fails two guards gets the code of the first.
  def test_guards_of_two_codes_that_change_places_break
    eleven = ->(mod) { mod.make(n: 11) }
    three = ->(mod) { mod.make(n: 3) }
    # In the second row the list of codes stays the same.
    [[OverUnitsOver, UnitsOverOver], [OverUnitsOver, OverUnitsOverTurned]].each do |before, after|
      assert_equal %i[over units], codes(before, after, &eleven)
      [compared(before, after), compared(after, before)].each do |changes|
        assert breaking?(changes), after.name
        # A point that moved beside another of its code isn't one that is gone.
        refute_includes changes.map(&:message).join, "fewer points", after.name
      end
    end

    assert_equal %i[over over], codes(OverOverUnits, OverOverUnitsTurned, &eleven)
    assert_equal %i[shown], compared(OverOverUnits, OverOverUnitsTurned).map(&:kind)
    assert_equal [:over, nil], codes(OverUnitsOver, OverUnits, &three)
    assert_equal %i[compatible compatible], compared(OverUnitsOver, OverUnits).map(&:kind)
  end

  def test_parts_that_change_places_break_when_a_call_gets_another_code
    # Nothing is on the shelf, and the region is of another store.
    call = lambda do |mod|
      region = Thread.new { Pinky.from_empty { mod.build_region.value[:region_id] } }.value
      mod.run(shelf_id: mod.build_shelf.value[:shelf_id], region_id: region)
    end
    # Two :not_found meet in the first. In the second, both parts have the same codes, so the flow's list doesn't change.
    [[TakeRate, RateTake], [TakeFill, FillTake]].each do |before, after|
      assert_equal %i[empty not_found], codes(before, after, &call)
      changes = compared(before, after)
      assert breaking?(changes), after.name
      refute_includes changes.map(&:message).join, "fewer points"
    end

    # No part refuses anything, so only the order says that something changed.
    assert_equal [nil, nil], codes(NoteStamp, StampNote, &:run)
    assert_equal %i[not_judged shown], compared(NoteStamp, StampNote).map(&:kind).uniq
  end

  def test_a_limit_of_a_part_that_is_not_exposed_breaks_when_an_answer_can_go_past_it
    at = ->(rate) { ->(mod) { mod.checkout(region_id: mod.open(rate:).value[:region_id]) } }
    kinds = ->(before, after) { compared(before, after).map(&:kind) }

    assert_equal [nil, :invalid_input], codes(From50To30, From50To20, &at[25])
    assert_equal %i[breaking], kinds[From50To30, From50To20]
    assert_equal %i[compatible], kinds[From50To20, From50To30]
    # Another input of the same part, which the list of codes doesn't show: it has :invalid_input already.
    assert_equal [:invalid_input, :invalid_input], codes(From50To30, From50To30And40, &at[45])
    assert_equal %i[breaking], kinds[From50To30, From50To30And40]
    # No answer goes past 10.
    assert_equal [nil, nil], codes(From10To30, From10To20, &at[10])
    assert_empty kinds[From10To30, From10To20]
  end

  def test_what_a_part_asks_of_an_answer_is_recorded_only_when_it_could_fail
    asked = ->(mod) { call(contract(mod), "checkout").parts.last.takes.map { |taken| [taken.min, taken.max] } }
    assert_equal [[nil, 30], [nil, nil]], asked[From50To30]
    assert_equal [[nil, nil], [nil, nil]], asked[From10To30]
    # A bookmark's id may be of any kind, and the id that `Build` gives is a door's.
    twice, fresh = %w[twice fresh].map { |name| call(contract(Paints), name).parts.last.takes.first.of }
    assert_equal ["ContractTest::Paints::Door", nil], [twice, fresh]
  end

  # Its contract would say nothing of the rule.
  def test_a_rule_in_a_module_inside_the_module_is_refused
    error = assert_raises(ArgumentError) { contract(Nesting) }
    assert_match(/Inner::Tree has a rule, and isn't directly in .*Nesting.*\nNext: /, error.message)

    passed = check(Nesting)
    failing = passed.proof.levels.with(rules: passed.proof.levels.rules.map { |rule| rule.with(level: :runtime) })
    assert_raises(Contract::NotPassed) { Contract.write([passed.with(proof: passed.proof.with(levels: failing))]) }
  end

  def test_the_values_that_the_search_tried_for_each_input
    contract = contract(Shop)

    assert_equal [1, 2, 9, 10], input(contract, "checkout", "units").tried
    assert_equal [0, 1, 2, 8, 9], input(contract, "checkout", "rate").tried
    assert_nil input(contract, "checkout", "quote_id").tried
    # Its flow says what it was given.
    assert_nil input(contract, "place", "units").tried
  end

  def test_an_input_that_no_run_was_given_tried_nothing
    # A search of no step at all, which pinky.yml doesn't allow: a search that stops early can leave a call out too.
    assert_empty input(contract(Shop, bounds: BOUNDS.with(steps: 0)), "checkout", "units").tried
  end

  # From the code to the comparison: an answer that takes the caller's place (#149), and a limit that is raised (#145).
  def test_two_contracts_written_from_code_are_compared
    renamed = ->(mod) { Contract.read(contract(mod).to_s.gsub("#{mod.name}::", "ContractTest::Shop::").sub("\"#{mod.name}\"", '"ContractTest::Shop"'), Shop.name) }
    compared = ->(before, after) { Contract::Comparison.new(before, after).changes.map { |change| [change.kind, change.where.delete_prefix("ContractTest::Shop: ")] } }
    ten = contract(Shop)

    assert_empty compared[ten, renamed[Shop]]
    assert_includes compared[ten, renamed[ShopThatAnswersTheRate]], [:not_judged, "checkout"]
    assert_equal [[:weakening, "checkout"], [:compatible, "checkout"], [:compatible, "checkout"], [:compatible, "place"]], compared[ten, renamed[ShopOfTwenty]]
  end

  # RFC 0016: a limit that goes from 10 to 2, and then to 20.
  def test_a_value_that_a_limit_no_longer_allows_is_remembered_until_it_is_allowed_again
    under = ->(mod, text) { { mod.name => text.gsub("ContractTest::Shop\"", "#{mod.name}\"").gsub("ContractTest::ShopOfTwo\"", "#{mod.name}\"") } }
    ten = contract(Shop)
    two = contract(ShopOfTwo, before: under[ShopOfTwo, ten.to_s])
    units = input(two, "checkout", "units")
    assert_equal [[1, 2], [9, 10]], [units.tried, units.not_allowed]
    # Checked again, it still remembers.
    assert_equal two, contract(ShopOfTwo, before: { ShopOfTwo.name => two.to_s })

    twenty = input(contract(ShopOfTwenty, before: under[ShopOfTwenty, two.to_s]), "checkout", "units")
    assert_equal [[1, 2, 19, 20], nil], [twenty.tried, twenty.not_allowed]
    # With no file from before, there is nothing to remember.
    assert_nil input(contract(ShopOfTwo), "checkout", "units").not_allowed
  end

  def test_the_constants_that_are_a_number_a_text_or_a_list_of_those
    constants = contract(Printers).constants.to_h { |constant| [constant.name, constant.value] }

    assert_equal({ "BEDS" => '[1, "two"]', "HOTEND_CAP_C" => "500", "NAME" => '"é\n"', "Printer::WIDTH" => "2", "RATIO" => "(1/3)", "Sizes::MOST" => "8" }, constants)
  end

  def test_a_contract_reads_back_as_it_was_written
    [Shop, ShopThatSettles, Doors, Printers].each do |mod|
      contract = contract(mod)

      assert_equal contract, Contract.read(contract.to_s, mod.name)
    end
  end

  def test_a_level_from_a_later_version_is_read
    text = contract(Shop).to_s.sub('"level": "proved"', '"level": "blessed"')

    assert_equal "blessed", Contract.read(text, Shop.name).rules.first.level
  end

  # Laid out as Pinky writes it, so that only the edit is wrong.
  def edited(text)
    held = JSON.parse(text)
    yield held
    "#{Contract::Text.__send__(:written, held, "")}\n"
  end

  # What can't be read whole is an error that says what to do, and never a contract with less in it. Each edit is refused
  # for its own reason.
  def test_a_file_that_cannot_be_read_is_an_error
    text = contract(Shop).to_s
    checkout = ->(&edit) { edited(text) { |held| edit[held["calls"][0]] } }
    units = ->(&edit) { checkout.() { |call| edit[call["inputs"][1]] } }
    taken = ->(**more) { checkout.() { |call| call["parts"][1]["takes"][0] = { "name" => "units" }.merge(more.transform_keys(&:to_s)) } }
    lookup = "ContractTest::Shop::Lookup"
    assert_equal text, edited(text) { |_| nil }

    {
      "" => //, "<<<<<<< HEAD\n#{text}" => //, text[0, text.size / 2] => //, "[]" => /the file isn't an object/, "\xFF" => /UTF-8/,
      edited(text) { |held| held["module"] = "Other" } => /of the module Other/, edited(text) { |held| held.delete("rules") } => /rules isn't a list/,
      edited(text) { |held| held["format"] = 2 } => /format 2,/, edited(text) { |held| held.delete("format") } => /format nil/,
      text.sub('"format": 1', '"format": 1.0') => /format 1.0,/,
      edited(text) { |held| held["spec"] = {} } => /has spec/, checkout.() { |call| call["cost"] = 1 } => /has cost/,
      edited(text) { |held| held["rules"][0].delete("level") } => /level is missing/,
      edited(text) { |held| held["rules"] *= 2 } => /rules has an entry twice/, edited(text) { |held| held["calls"] *= 2 } => /calls has an entry twice/,
      units.() { |input| input["min"] = "1" } => /min isn't a whole number/, units.() { |input| input["min"] = nil } => /min isn't a whole number/,
      units.() { |input| input["min"] = 11 } => /min: above its max:/, units.() { |input| input.delete("tried") } => /doesn't say what was tried/,
      units.() { |input| input["tried"] = [1, "a"] } => /isn't Integer/, units.() { |input| input["not_allowed"] = ["a"] } => /isn't Integer/,
      units.() { |input| input["not_allowed"] = [3] } => /its limits allow/,
      checkout.() { |call| call["inputs"][0]["tried"] = [1] } => /has tried/,
      edited(text) { |held| held["calls"].find { |call| call["name"] == "place" }["inputs"][0]["tried"] = [1] } => /has tried/,
      edited(text) { |held| held["rules"][0]["level"] = "runtime" } => /doesn't say that the app accepts it/,
      edited(text) { |held| held["rules"][0]["accept"] = "searched" } => /doesn't say why/,
      edited(text) { |held| held["search"]["steps_covered"] = 9 } => /covers 9 steps of 2/, edited(text) { |held| held["search"]["exhausted"] = false } => /say otherwise/,
      taken.(from: "caller", input: "nothing") => /the flow doesn't have/,
      taken.(from: lookup, part: 9, answer: "merchant") => /isn't part 9/, taken.(from: "ContractTest::Shop::Place", part: 2, answer: "order_id") => /before it/,
      taken.(from: lookup, part: 1, answer: "rate") => /doesn't answer it/, taken.(from: lookup, part: 1, answer: "merchant", min: 2, max: 1) => /min: above its max:/,
      taken.(from: "caller", input: "units", max: 1) => /has max/, checkout.() { |call| call["parts"][0]["refusals"] = [] } => /aren't those of its parts/
    }.each do |bytes, why|
      error = assert_raises(Contract::Unreadable, bytes) { Contract.read(bytes, Shop.name) }
      assert_match(/\AThe contract file of ContractTest::Shop .*\nNext: .+\z/m, error.message)
      assert_match(why, error.message)
      refute_match(/isn't as Pinky wrote it/, error.message)
    end
  end

  # The versions of the json gem differ in what they pass over, and an app has its own. The first three hide a part of the
  # file, and the last comes from another layout.
  def test_a_text_that_pinky_does_not_write_is_an_error_whatever_json_passes_over
    text = contract(Shop).to_s
    rule = text.lines.find { |line| line.include?('"level": "proved"') }.chomp
    { "a second list of rules" => text.sub(/\n\}\n\z/, ",\n  \"rules\": []\n}\n"), "a second list of calls" => text.sub(/\n\}\n\z/, ",\n  \"calls\": []\n}\n"),
      "a second level" => text.sub('"level": "proved"', '"level": "runtime", "level": "proved"'), "a rule in a comment" => text.sub(rule, "/*#{rule}*/"),
      "a comment" => text.sub("\n", " // mine\n"), "another layout" => JSON.generate(JSON.parse(text)) }.each do |what, bytes|
      refute_equal text, bytes
      assert_raises(Contract::Unreadable, what) { Contract.read(bytes, Shop.name) }
    end
    # Git on Windows may write the lines so.
    assert_equal contract(Shop), Contract.read(text.gsub("\n", "\r\n"), Shop.name)
  end

  # Else a check would forget what the file remembers.
  def test_a_file_from_before_that_cannot_be_read_stops_the_writing
    assert_raises(Contract::Unreadable) { contract(Shop, before: { Shop.name => "{}" }) }
  end
end
