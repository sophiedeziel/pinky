# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky/internal/proof"

# A state past a limit is one finding about the operation, and no rule loses anything to it (#125; RFC 0007).
class ProofPastLimitTest < Minitest::Test
  Proof = Pinky::Internal::Proof
  BOUNDS = Pinky::Internal::Search::BOUNDS.with(steps: 2, per_kind: 1)

  def findings(result, sentence)
    result.claims.find { |claim| claim.rule.sentence == sentence }.steps.flat_map(&:findings)
  end

  def level(result, sentence) = result.levels.rules.find { |rule| rule.sentence == sentence }

  # Each run of a test makes modules of its own, which `ObjectSpace` may still hold, so each has its own name.
  def named(name, mod)
    constant = "#{name}#{mod.object_id}"
    Object.const_set(constant, mod)
    (@named ||= []) << constant
    mod
  end

  def teardown = @named&.each { |constant| Object.send(:remove_const, constant) }

  # What the app's code may ask of the error it rescues. Each answers true for the error that production raises.
  ASKED = {
    "class" => ->(e) { e.class == Pinky::Violation },
    "instance_of?" => ->(e) { e.instance_of?(Pinky::Violation) },
    "ancestors" => ->(e) { e.singleton_class.ancestors.first(2) == [e.singleton_class, Pinky::Violation] },
    "instance_variables" => ->(e) { e.instance_variables.empty? && e.singleton_methods.empty? }
  }.freeze

  # A counter that rescues the error of a value past its limit, in `evolve` or in `decide`, and keeps what `asked` says
  # of it. The rule breaks when it says yes.
  def rescuing(asked, where)
    Module.new do
      made = const_set(:Made, Class.new(Pinky::Event))
      set = const_set(:Set, Class.new(Pinky::Event) { field :n, Integer; field :broken, Integer })
      small = const_set(:Small, Class.new(Pinky::Internal::Value) { field :n, Integer, max: 10 })
      counter = const_set(:Counter, Class.new(Pinky::Aggregate) {
        field :n, Integer, max: 10
        field :broken, Integer
        invariant("never broken") { |one| one.broken != 1 }
        evolve do
          creates(made) { |_| new(n: 0, broken: 0) }
          on(set) do |one, event|
            next one.with(broken: event.broken) if where == :decide

            begin
              one.with(n: event.n)
            rescue Pinky::Violation => e
              one.with(broken: asked.call(e) ? 1 : 0)
            end
          end
        end
      })
      const_set(:Make, Class.new(Pinky::Operation) { creates counter; emits made; define_method(:decide) { |_| [made.new] } })
      const_set(:Put, Class.new(Pinky::Operation) {
        changes counter
        emits set
        input { field :n, Integer, min: 0, max: 20 }
        define_method(:decide) do |_, input|
          broken = 0
          if where == :decide
            begin
              small.new(n: input.n)
            rescue Pinky::Violation => e
              broken = asked.call(e) ? 1 : 0
            end
          end
          [set.new(n: input.n, broken:)]
        end
      })
      extend Pinky::Module
      exposes :make, :put
    end
  end

  # A check raises what production raises, so the app's code goes the same way in both.
  def test_the_app_cannot_tell_the_error_of_a_check_from_productions
    %i[evolve decide].each do |where|
      ASKED.each do |name, asked|
        result = Proof.run(named("Rescuing", rescuing(asked, where)), bounds: BOUNDS)

        assert_equal [:counterexample], findings(result, "never broken").map(&:kind).uniq, "#{where}, #{name}"
        refute_predicate result.levels, :pass?, "#{where}, #{name}"
      end
    end
  end

  # An entry that only a flow creates. With the same account twice, what it moves is below 0, which is past its limit.
  def transfer(guarded:, limit:)
    accounts = Module.new do
      opened = const_set(:Opened, Class.new(Pinky::Event))
      account = const_set(:Account, Class.new(Pinky::Aggregate) { evolve { creates(opened) { |_| new } } })
      const_set(:Open, Class.new(Pinky::Operation) { creates account; emits opened; define_method(:decide) { |_| [opened.new] } })
      extend Pinky::Module
      exposes :open
    end
    named("PastLimitAccounts", accounts)
    books = Module.new do
      recorded = const_set(:Recorded, Class.new(Pinky::Event) { field :moved, Integer })
      entry = const_set(:Entry, Class.new(Pinky::Aggregate) {
        field :moved, Integer, min: 0
        invariant("a transfer moves at most the limit") { |one| one.moved <= limit }
        evolve { creates(recorded) { |event| new(moved: event.moved) } }
      })
      record = const_set(:RecordEntry, Class.new(Pinky::Operation) {
        creates entry
        emits recorded
        input { field :from_id, Pinky::Id; field :to_id, Pinky::Id; field :amount, Integer, min: 1 }
        requires("two accounts", refusal: :same_account) { |input| input.from_id != input.to_id } if guarded
        define_method(:decide) { |i| [recorded.new(moved: i.from_id == i.to_id ? 0 - i.amount : i.amount)] }
      })
      const_set(:Transfer, Class.new(Pinky::Flow) { part record })
      extend Pinky::Module
      exposes :transfer
      exposes :record_entry, to: :flows
    end
    [accounts, named("PastLimitBooks", books)]
  end

  # What Z3 found passes no limit. The flow's run takes ids of its own, and may pass one instead: that run is still the
  # rule's finding.
  def test_a_flows_run_takes_nothing_from_the_rule
    [[false, 10], [false, 1], [true, 10]].each do |guarded, limit|
      result = Proof.run(*transfer(guarded:, limit:), bounds: BOUNDS)
      sentence = "a transfer moves at most the limit"

      assert_includes findings(result, sentence).map(&:kind), :counterexample, "guarded: #{guarded}, limit: #{limit}"
      refute_includes findings(result, sentence).map(&:kind), :fault, "guarded: #{guarded}, limit: #{limit}"
      assert_equal "runtime", level(result, sentence).level.name.to_s, "guarded: #{guarded}, limit: #{limit}"
    end
  end

  # An order of a flow takes what is left of the boxes. Z3 passes the limit of `left` with more boxes than the flow gives,
  # and the run with the flow's own breaks the second rule.
  def boxes(rules)
    stocks = Module.new do
      stocked = const_set(:Stocked, Class.new(Pinky::Event))
      shelf = const_set(:Shelf, Class.new(Pinky::Aggregate) {
        field :boxes, Integer, min: 0
        evolve { creates(stocked) { |_| new(boxes: 4) } }
      })
      const_set(:Stock, Class.new(Pinky::Operation) { creates shelf; emits stocked; define_method(:decide) { |_| [stocked.new] } })
      const_set(:CheckShelf, Class.new(Pinky::Operation) { reads shelf; answers :boxes })
      extend Pinky::Module
      exposes :stock
      exposes :check_shelf, to: :flows
    end
    named("PastLimitStocks", stocks)
    orders = Module.new do
      placed = const_set(:Placed, Class.new(Pinky::Event) { field :quantity, Integer; field :boxes, Integer })
      order = const_set(:Order, Class.new(Pinky::Aggregate) {
        field :quantity, Integer, min: 1
        field :left, Integer, min: 0
        rules.each do |rule|
          if rule == :pairs
            invariant("boxes are left in pairs", accept: :runtime, because: "checked by hand") { |one| one.left.even? }
          else
            invariant("an order is of 3 or more") { |one| one.quantity >= 3 }
          end
        end
        evolve { creates(placed) { |event| new(quantity: event.quantity, left: event.boxes - event.quantity) } }
      })
      place = const_set(:Place, Class.new(Pinky::Operation) {
        creates order
        emits placed
        input { field :quantity, Integer; field :boxes, Integer, min: 0 }
        requires("an order is of 3 boxes or more", refusal: :too_small) { |input| input.quantity >= 3 }
        define_method(:decide) { |input| [placed.new(quantity: input.quantity, boxes: input.boxes)] }
      })
      lookup = stocks.const_get(:CheckShelf)
      const_set(:PlaceOrder, Class.new(Pinky::Flow) { part lookup; part place })
      extend Pinky::Module
      exposes :place_order
      exposes :place, to: :flows
    end
    [stocks, named("PastLimitOrders", orders)]
  end

  def test_the_order_of_two_rules_hides_no_break
    [%i[pairs], %i[pairs size], %i[size pairs]].each do |rules|
      result = Proof.run(*boxes(rules), bounds: BOUNDS)

      assert_equal [:counterexample], findings(result, "boxes are left in pairs").map(&:kind), rules.inspect
      refute_predicate level(result, "boxes are left in pairs"), :pass?, rules.inspect
    end
  end

  def test_below_a_min_the_advice_is_to_lower_it
    mod = Module.new do
      made = const_set(:Made, Class.new(Pinky::Event))
      taken = const_set(:Taken, Class.new(Pinky::Event))
      stock = const_set(:Stock, Class.new(Pinky::Aggregate) {
        field :left, Integer, min: 0, max: 5
        invariant("five at most") { |one| one.left <= 5 }
        evolve do
          creates(made) { |_| new(left: 1) }
          on(taken) { |one, _| one.with(left: one.left - 1) }
        end
      })
      const_set(:Make, Class.new(Pinky::Operation) { creates stock; emits made; define_method(:decide) { |_| [made.new] } })
      const_set(:Take, Class.new(Pinky::Operation) { changes stock; emits taken; define_method(:decide) { |_, _| [taken.new] } })
      extend Pinky::Module
      exposes :make, :take
    end
    result = Proof.run(named("Taking", mod), bounds: BOUNDS)
    message = result.levels.overflows.fetch(0).message

    assert_match(/^Next: refuse this call with a guard, or lower the limit of left\.\z/, message)
    refute_match(/raise the limit/, message)
  end

  # A check is made again when the app's code changed Integer while it ran (#228). The second one tells each passed limit
  # once, and keeps nothing of the first.
  def test_a_second_attempt_keeps_nothing_of_the_first
    Dir.mktmpdir do |folder|
      File.write("#{folder}/lazy.rb", "class Integer\n  def lazily = self\nend\n")
      File.write("#{folder}/app.rb", <<~RUBY)
        require "pinky/internal/proof"
        module Shop
          extend Pinky::Module
          exposes :open, :add
          class Opened < Pinky::Event; end
          class Added < Pinky::Event; end
          class Box < Pinky::Aggregate
            field :n, Integer, min: 0, max: 1
            invariant("never negative") { |box| box.n >= 0 }
            evolve do
              creates(Opened) { |_| require(#{"#{folder}/lazy.rb".inspect}); new(n: 0) }
              on(Added) { |box, _| box.with(n: box.n + 1) }
            end
          end
          class Open < Pinky::Operation
            creates Box
            emits Opened
            def decide(_) = [Opened.new]
          end
          class Add < Pinky::Operation
            changes Box
            emits Added
            def decide(_box, _input) = [Added.new]
          end
        end
        attempts = 0
        Pinky::Internal::Proof.singleton_class.prepend(Module.new { define_method(:attempt) { |*given| attempts += 1; super(*given) } })
        result = Pinky::Internal::Proof.run(Shop)
        puts attempts, result.levels.overflows.size, result.claims.count { |claim| claim.rule.is_a?(Pinky::Internal::Proof::Limit) }
      RUBY
      out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "#{folder}/app.rb")

      assert_predicate status, :success?, err
      assert_equal %w[2 1 1], out.split
    end
  end
end
