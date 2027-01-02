# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky-cli"
require "pinky/internal/proof"
require_relative "support/contracts"
require_relative "support/contract_modules"
require_relative "support/saved_levels"

# The contract file: what it records, when it is written, and reading it back (#27; RFC 0008, "The contract file"; RFC
# 0012, "In the contract"; RFC 0016, "The ratchet" and "Constants and limits, without a spec").
class ContractTest < Minitest::Test
  include Contracts
  include SavedLevels

  ROOT = File.expand_path("../..", __dir__)
  SUPPORT = File.expand_path("support", __dir__)
  RUBY = [RbConfig.ruby, "-w", "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze

  # The modules whose levels are saved.
  LEVELED = [Shop, ShopThatAnswersTheRate, ShopOfTwo, ShopOfTwenty, ShopThatSettles, ShipBill, BillShip, PaintClean, CleanPaint, ShutLock, LockShut, BillPackTax, PackBillTax,
             BillShipLooser, BillShipTighter, ShipBillLooser, ShipBillFive, BillShipFive, LeastPack, PackLeast, WholePack, PackWhole, OtherRate, ShipAlone, Doors, Paints].freeze
  SavedLevels.record(LEVELED.to_h { |mod| [mod.name, new("record").check(mod)] }) if ENV["RECORD"]

  # One module whose rule is proved, one whose rule is only searched, and one with a machine. `rake recorded` compares them all: until
  # it runs, nothing notices a prover that gives one of the others another level.
  def test_the_saved_levels_give_the_contract_that_a_real_proof_gives
    assert_equal LEVELED.map(&:name), SavedLevels.saved.keys
    compared = ENV["RECORDED"] == "compare" ? LEVELED : [Shop, ShopThatSettles, ShutLock]
    compared.each { |mod| assert_equal contract(mod), contract_with_saved_levels(mod) }
  end

  def contract_with_saved_levels(mod, before: {}) = Contract.write([check_with_saved_levels(mod)], before:).fetch(mod.name)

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
      extend Pinky::BoundedContext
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
      extend Pinky::BoundedContext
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
      const_set(:See, Class.new(Pinky::Operation) { reads shelf; answers :left })
      const_set(:Note, Class.new(Pinky::Operation) { creates shelf; emits built; define_method(:decide) { |_input| [built.new] } })
      const_set(:Stamp, Class.new(Pinky::Operation) { creates region; emits built; define_method(:decide) { |_input| [built.new] } })
      all = parts.map { |name| const_get(name) }
      const_set(:Run, Class.new(Pinky::Flow) { all.each { |one| part one } })
      extend Pinky::BoundedContext
      exposes :build_shelf, :build_region, :run
    end
  end

  # Each ends with a read of what an earlier part found. The flow's list of codes is the same in both.
  TakeFillSeeRate, RateFillSeeTake = [%i[Take Fill See Rate], %i[Rate Fill See Take]].map { |parts| flowing(parts) }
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
      extend Pinky::BoundedContext
      exposes :open, :checkout
    end
  end

  From50To30, From50To20, From10To30, From10To20, From50To30And40 = [[50, 30], [50, 20], [10, 30], [10, 20], [50, 30, 40]].map { |limits| inner(*limits) }

  # A flow of `Look`, which answers a quote's price and other number, then `parts`, each with what it asks of them, an
  # Integer unless it says (#328).
  # No rule, so no level to save.
  def self.nearing(parts)
    Module.new do
      offered = const_set(:Offered, Class.new(Pinky::Event) { field :price, Integer; field :other, Integer })
      built = const_set(:Built, Class.new(Pinky::Event))
      quote = const_set(:Quote, Class.new(Pinky::Aggregate) {
        field :price, Integer
        field :other, Integer
        evolve { creates(offered) { |event| new(price: event.price, other: event.other) } }
      })
      const_set(:Offer, Class.new(Pinky::Operation) {
        creates quote
        emits offered
        input { field :price, Integer; field :other, Integer }
        define_method(:decide) { |input| [offered.new(price: input.price, other: input.other)] }
      })
      look = const_set(:Look, Class.new(Pinky::Operation) { reads quote; answers :price, :other })
      all = parts.map do |name, asked|
        kind = const_set("#{name}Note", Class.new(Pinky::Aggregate) { evolve { creates(built) { |_| new } } })
        const_set(name, Class.new(Pinky::Operation) {
          creates kind
          emits built
          input { asked.each { |value, limits| field value, limits.fetch(:type, Integer), **limits.except(:type) } }
          define_method(:decide) { |_input| [built.new] }
        })
      end
      const_set(:Checkout, Class.new(Pinky::Flow) { [look, *all].each { |one| part one } })
      extend Pinky::BoundedContext
      exposes :offer, :checkout
    end
  end

  PLACE30 = [:Place, { price: { max: 30 }, other: { max: 30 } }].freeze
  Placed30 = nearing([PLACE30])
  Near5Placed, Near30Placed, Near50Placed = [5, 30, 50].map { |most| nearing([[:Near, { price: { max: most } }], PLACE30]) }
  PlacedNear5, PlacedNear50 = [5, 50].map { |most| nearing([PLACE30, [:Near, { price: { max: most } }]]) }
  # Two values: the price only fits a looser limit, and the other number a tighter one.
  NearOther5Placed, NearMin5Placed = nearing([[:Near, { price: { max: 50 }, other: { max: 5 } }], PLACE30]), nearing([[:Near, { price: { min: 5 } }], PLACE30])
  NearTextPlaced = nearing([[:Near, { price: { type: String } }], PLACE30])
  # Only the other number had a limit. Or two parts asked for the price, with a least of 2 and 0.
  OtherPlaced30 = nearing([[:Place, { price: {}, other: { max: 30 } }]])
  NearPriceOtherPlaced30 = nearing([[:Near, { price: { max: 30 } }], [:Place, { price: {}, other: { max: 30 } }]])
  Mid10Placed30, Mid10Near20Placed30, Near8Mid10Placed30 = [[], [[:Near, { price: { max: 20 } }]], nil].map do |near|
    mid = [:Mid, { price: { min: 2, max: 10 } }]
    place = [:Place, { price: { min: 0, max: 30 }, other: { max: 30 } }]
    nearing(near ? [mid, *near, place] : [[:Near, { price: { min: 1, max: 8 } }], mid, place])
  end

  # A flow `banning` of `parts`, each with its renames, for the kind of an id that an earlier part answers (#408). `Open`
  # creates an account and `Write` a note, and each answers its own id. `AddBan` keeps the caller's blockee_id, a plain
  # id, and answers it. `Relay` keeps the caller's other_id and answers it as blockee_id. `CheckAccount` takes an id of an
  # account, and refuses one of another kind.
  # No rule, so no level to save.
  def self.banned(parts)
    Module.new do
      opened = const_set(:Opened, Class.new(Pinky::Event))
      noted = const_set(:Noted, Class.new(Pinky::Event))
      banned = const_set(:Banned, Class.new(Pinky::Event) { field :blockee_id, Pinky::Id })
      account = const_set(:Account, Class.new(Pinky::Aggregate) { field :handle, String; evolve { creates(opened) { |_| new(handle: "a") } } })
      note = const_set(:Note, Class.new(Pinky::Aggregate) { evolve { creates(noted) { |_| new } } })
      ban = const_set(:Ban, Class.new(Pinky::Aggregate) { field :blockee_id, Pinky::Id; evolve { creates(banned) { |event| new(blockee_id: event.blockee_id) } } })
      const_set(:Open, Class.new(Pinky::Operation) { creates account; emits opened; define_method(:decide) { |_input| [opened.new] } })
      const_set(:Write, Class.new(Pinky::Operation) { creates note; emits noted; define_method(:decide) { |_input| [noted.new] } })
      { AddBan: :blockee_id, Relay: :other_id }.each do |name, given|
        const_set(name, Class.new(Pinky::Operation) {
          creates ban
          emits banned
          input { field given, Pinky::Id }
          answers :blockee_id
          define_method(:decide) { |input| [banned.new(blockee_id: input.public_send(given))] }
        })
      end
      const_set(:CheckAccount, Class.new(Pinky::Operation) { reads account; answers :handle })
      all = parts.map { |name, renames| [const_get(name), renames || {}] }
      const_set(:Banning, Class.new(Pinky::Flow) { all.each { |one, renames| part one, **renames } })
      extend Pinky::BoundedContext
      exposes :open, :write, :banning
    end
  end

  BLOCKEE = [:CheckAccount, { account_id: :blockee_id }].freeze
  BanOnly, BanChecked = banned([:AddBan]), banned([:AddBan, BLOCKEE])
  OpenOnly, OpenChecked = banned([:Open]), banned(%i[Open CheckAccount])
  WriteOnly, WriteChecked = banned([:Write]), banned([:Write, [:CheckAccount, { account_id: :note_id }]])
  # `Relay`, between the two, answers a plain id as account_id in the place of what `Open` answered.
  RelayOnly, RelayChecked = banned([:Open, [:Relay, { blockee_id: :account_id }]]), banned([:Open, [:Relay, { blockee_id: :account_id }], :CheckAccount])

  # The flows of RFC 0019. `Checkout` runs `parts`, each with its renames. A quote's rate is 7. `Lookup` answers `lookup`
  # of the quote, and takes a rate too when it `asks`. `Raise` creates a note and answers the rate 107, and `Late` one of
  # 207. `Place` keeps the rate and the units it is given in an order.
  def self.sourced(parts, lookup: [:merchant], asks: false, place: :Place)
    Module.new do
      quoted = const_set(:Quoted, Class.new(Pinky::Event))
      changed = const_set(:Changed, Class.new(Pinky::Event))
      quote = const_set(:Quote, Class.new(Pinky::Aggregate) {
        field :rate, Integer
        field :merchant, Integer
        evolve { creates(quoted) { |_| new(rate: 7, merchant: 1) }; on(changed) { |one, _| one.with(rate: 9) } }
      })
      noted = const_set(:Noted, Class.new(Pinky::Event) { field :rate, Integer })
      note = const_set(:Note, Class.new(Pinky::Aggregate) { evolve { creates(noted) { |_| new } } })
      placed = const_set(:Placed, Class.new(Pinky::Event) { field :rate, Integer; field :units, Integer })
      order = const_set(:Order, Class.new(Pinky::Aggregate) {
        field :rate, Integer
        field :units, Integer
        evolve { creates(placed) { |event| new(rate: event.rate, units: event.units) } }
      })
      const_set(:MakeQuote, Class.new(Pinky::Operation) { creates quote; emits quoted; define_method(:decide) { |_input| [quoted.new] } })
      const_set(:Lookup, Class.new(Pinky::Operation) { reads quote; answers(*lookup); input { field :rate, Integer } if asks })
      const_set(:Change, Class.new(Pinky::Operation) { changes quote; emits changed; define_method(:decide) { |_quote, _input| [changed.new] } })
      { Raise: 107, Late: 207 }.each do |name, rate|
        const_set(name, Class.new(Pinky::Operation) { creates note; emits noted; answers :rate; define_method(:decide) { |_input| [noted.new(rate:)] } })
      end
      const_set(place, Class.new(Pinky::Operation) {
        creates order
        emits placed
        input { field :rate, Integer; field :units, Integer }
        define_method(:decide) { |input| [placed.new(rate: input.rate, units: input.units)] }
      })
      const_set(:ShowOrder, Class.new(Pinky::Operation) { reads order; answers :rate, :units })
      all = parts.map { |name, renames| [const_get(name), renames || {}] }
      const_set(:Checkout, Class.new(Pinky::Flow) { all.each { |one, renames| part one, **renames } })
      extend Pinky::BoundedContext
      exposes :make_quote, :checkout, :show_order
    end
  end

  Merchant = sourced([:Lookup, :Place])
  MerchantAndRate = sourced([:Lookup, :Place], lookup: %i[merchant rate])
  AskedMerchant = sourced([:Lookup, :Place], asks: true)
  AskedRate = sourced([:Lookup, :Place], lookup: %i[merchant rate], asks: true)
  NoMerchant = sourced([:Lookup, :Place], lookup: %i[rate], asks: true)
  RaisedBetween = sourced([:Lookup, [:Raise, { rate: :raised }], :Place], lookup: %i[rate])
  RaisedInPlace = sourced([:Lookup, :Raise, :Place], lookup: %i[rate])
  LateAside = sourced([:Lookup, :Place, [:Late, { rate: :late }]], lookup: %i[rate])
  LateInPlace = sourced([:Lookup, :Place, :Late], lookup: %i[rate])
  Straight = sourced([[:Place, { rate: :first, units: :second }]])
  Swapped = sourced([[:Place, { rate: :second, units: :first }]])
  RateThenChange = sourced([:Lookup, :Change, :Place], lookup: %i[rate])
  ChangeThenRate = sourced([:Change, :Lookup, :Place], lookup: %i[rate])
  Renamed = sourced([:Lookup, :Order2], lookup: %i[merchant rate], place: :Order2)

  # A flow of `Take`, whose guards are `names` of GUARDS, and `Leave`, which has none.
  def self.guarded_part(names)
    Module.new do
      made = const_set(:Made, Class.new(Pinky::Event))
      %i[Thing Other].each { |name| const_set(name, Class.new(Pinky::Aggregate) { evolve { creates(made) { |_| new } } }) }
      thing, other = const_get(:Thing), const_get(:Other)
      take = const_set(:Take, Class.new(Pinky::Operation) {
        creates thing
        emits made
        input { field :n, Integer }
        names.each { |name| requires(name.name, refusal: GUARDS[name].first, &GUARDS[name].last) }
        define_method(:decide) { |_input| [made.new] }
      })
      leave = const_set(:Leave, Class.new(Pinky::Operation) { creates other; emits made; define_method(:decide) { |_input| [made.new] } })
      const_set(:Make, Class.new(Pinky::Flow) { part take; part leave })
      extend Pinky::BoundedContext
      exposes :make
    end
  end

  PartOverUnitsOver, PartUnitsOver, PartUnitsOverOver = [%i[not_three tiny small], %i[tiny small], %i[tiny not_three small]].map { |names| guarded_part(names) }

  # An aggregate of a module inside another one, which breaks no rule.
  module Nesting
    extend Pinky::BoundedContext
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
      extend Pinky::BoundedContext
      exposes :write
    end
  end

  NoteThatIsNumbered = note { |note| note.revision.to_s != "0" }
  NoteThatNothingBreaks = note { |note| note.revision.to_s.length > 0 }
  NoteThatAcceptsNothing = note(level: {}) { |note| note.revision.to_s != "0" }

  # Constants of every sort, one in a class inside, one with another name for a module, and one that isn't recorded.
  module Printers
    extend Pinky::BoundedContext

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

  def test_a_level_that_this_version_does_not_know_never_passes
    known = check(Shop)
    levels = known.proof.levels
    unknown = known.with(proof: known.proof.with(levels: levels.with(rules: levels.rules.map { |rule| rule.with(level: :blessed) })))

    assert_match(/:blessed, a level this version of Pinky doesn't know.*\nNext: /, assert_raises(Contract::NotPassed) { Contract.write([unknown]) }.message)
  end

  # The tests that take saved levels rest on it too: a module that gets a rule can't pass for one without.
  def test_a_rule_that_the_check_has_no_level_for_is_refused
    known = check_with_saved_levels(Shop)
    none = known.with(proof: known.proof.with(levels: known.proof.levels.with(rules: [])))

    assert_match(/\Athe check has no level for a rule of ContractTest::Shop::Order\.\nNext: /, assert_raises(ArgumentError) { Contract.write([none]) }.message)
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

  # RFC 0023: the same of a search with another `inputs:`, and of one that left inputs out.
  def test_levels_that_rest_on_a_search_of_other_inputs_are_refused
    levels = check(Shop)
    search = levels.search
    others = [search.with(bounds: search.bounds.with(inputs: 20_000)),
              search.with(coverage: search.coverage.with(left_out: { Shop => 20_000 }))]

    others.each do |other|
      assert_match(/another search.*\nNext: /, assert_raises(ArgumentError) { Contract.write([levels.with(search: other)]) }.message)
    end
  end

  # chirp's (#289), made small: with 2 steps, the search calls Weigh with one crate, where it has 4 inputs. Only the proof
  # calls it with two, where it has 9, to look for a run that breaks the rule.
  module Scales
    class Packed < Pinky::Event
      field :kilos, Integer
    end

    class Weighed < Pinky::Event
      field :left, Integer
      field :right, Integer
    end

    class Crate < Pinky::Aggregate
      field :kilos, Integer
      evolve { creates(Packed) { |event| new(kilos: event.kilos) } }
    end

    class Weighing < Pinky::Aggregate
      field :left, Integer
      field :right, Integer
      invariant("both sides weigh the same", accept: :searched, because: "a trial") { |weighing| weighing.left == weighing.right }
      evolve { creates(Weighed) { |event| new(left: event.left, right: event.right) } }
    end

    class Pack < Pinky::Operation
      creates Crate
      emits Packed
      input { field :kilos, Integer, min: 1, max: 2 }
      def decide(input) = [Packed.new(kilos: input.kilos)]
    end

    class Lift < Pinky::Operation
      reads Crate
      answers :kilos
    end

    class Note < Pinky::Operation
      creates Weighing
      emits Weighed
      input { %i[left right].each { |side| field side, Integer } }
      def decide(input) = [Weighed.new(left: input.left, right: input.right)]
    end

    class Weigh < Pinky::Flow
      part Lift, kilos: :left
      part Lift, crate_id: :other_id, kilos: :right
      part Note
    end

    extend Pinky::BoundedContext
    exposes :pack, :weigh
    exposes :lift, :note, to: :flows
  end

  # The check that is given has the search as it was before the proof, which knows nothing of the proof's own calls.
  def test_what_only_the_proof_left_out_is_no_other_search_and_did_not_finish
    checked = check(Scales, bounds: BOUNDS.with(per_kind: 2, inputs: 4))

    assert_equal [{}, true], [checked.search.left_out, checked.search.exhausted]
    assert_equal({ Scales::Weigh => 9 }, checked.proof.levels.search.left_out)
    written = Contract.write([checked]).fetch(Scales.name)
    refute written.search.exhausted
    assert_equal({ "pack" => nil, "weigh" => true, "lift" => nil, "note" => nil }, written.calls.to_h { |call| [call.name, call.in_part] }.slice("pack", "weigh", "lift", "note"))
    assert_equal written, Contract.read(written.to_s, Scales.name)
  end

  # The app whose file of format 1 is in support/, with a lower limit on the seats.
  module Port
    class Built < Pinky::Event
      field :seats, Integer
    end

    class Hired < Pinky::Event; end

    class Boat < Pinky::Aggregate
      field :seats, Integer
      invariant("a boat has a seat", refusal: :no_seat) { |boat| boat.seats >= 1 }
      evolve { creates(Built) { |event| new(seats: event.seats) } }
    end

    class Crew < Pinky::Aggregate
      evolve { creates(Hired) { |_| new } }
    end

    class Build < Pinky::Operation
      creates Boat
      emits Built
      input { field :seats, Integer, min: 1, max: 5 }
      def decide(input) = [Built.new(seats: input.seats)]
    end

    class Hire < Pinky::Operation
      creates Crew
      emits Hired
      input do
        field :for_what, Pinky::Id
        field :hours, Integer, min: 1, max: 9
      end
      def decide(_input) = [Hired.new]
    end

    extend Pinky::BoundedContext
    exposes :build, :hire
  end

  # RFC 0023, "In the contract, and in `pnk diff`".
  def test_the_file_says_what_was_tried_in_part_and_which_kinds_a_plain_id_was_given
    whole = contract(Port)
    build, hire = whole.calls
    kinds = %w[Boat Crew].map { |kind| "#{Port.name}::#{kind}" }
    assert_equal [10_000, true, nil, nil], [whole.search.inputs, whole.search.exhausted, build.in_part, hire.in_part]
    assert_equal [[kinds, nil], [nil, nil]], hire.inputs.map { |input| [input.kinds, input.given] }

    # From the empty system it has 8 inputs, and 12 once there is a boat.
    part = contract(Port, bounds: BOUNDS.with(inputs: 6))
    build, hire = part.calls
    assert_equal [6, false, 2, 2], [part.search.inputs, part.search.exhausted, part.search.steps, part.search.steps_covered]
    assert_equal [nil, true], [build.in_part, hire.in_part]
    assert_equal [[kinds, nil], [nil, 4]], hire.inputs.map { |input| [input.kinds, input.given] }
    assert_match(/"in_part": true/, part.to_s)
    assert_equal part, Contract.read(part.to_s, Port.name)
    # What such a file can't say.
    { edited(part.to_s) { |held| held["search"]["exhausted"] = true } => /says that it left no input out, and a call was tried in part/,
      edited(part.to_s) { |held| held["calls"].last["inputs"].last["given"] = 3 } => /hours was given fewer values than were tried/,
      # storefront (#320): this once hid that the call was tried in part.
      edited(part.to_s) { |held| held["search"]["exhausted"] = true; held["calls"].last.tap { |call| call.delete("in_part") }["inputs"].last.delete("given") } => /hire had more inputs than inputs: allows, and doesn't say/,
      edited(part.to_s) { |held| held["calls"].last["inputs"].last["given"] = 0 } => /hours was given no value/,
      edited(whole.to_s) { |held| held["search"]["exhausted"] = false } => /its steps say otherwise/ }.each do |text, words|
      assert_match(words, assert_raises(Contract::Unreadable) { Contract.read(text, Port.name) }.message)
    end
    refute_match(/in_part|given/, whole.to_s)

    # One input a call: the values that weren't chosen aren't tried, and the file says that there were more.
    one = contract(Port, bounds: BOUNDS.with(inputs: 1)).calls.last.inputs.last
    assert_operator one.tried.size, :<, one.given
  end

  # A search that never makes a call was given nothing for it. Else a later file would seem to take something away.
  def test_a_call_that_the_search_never_made_was_given_no_kinds
    checked = check(Port)
    coverage = checked.search.coverage.with(tried: checked.search.coverage.tried.except(Port::Hire))
    never = Contract::Declared.new(Port, checked.with(search: checked.search.with(coverage:)), nil).contract.calls.last

    assert_equal [[], []], [never.inputs[0].kinds, never.inputs[1].tried]
  end

  # A flow of one module with a part of another: they are searched together, and only Street has the call in part.
  module Depot
    class Parked < Pinky::Event
      field :row, Integer
    end

    class Slot < Pinky::Aggregate
      field :row, Integer
      invariant("a row has a number") { |slot| slot.row >= 0 }
      evolve { creates(Parked) { |event| new(row: event.row) } }
    end

    class Park < Pinky::Operation
      creates Slot
      emits Parked
      input { %i[row height].each { |name| field name, Integer, min: 0, max: 9 } }
      def decide(input) = [Parked.new(row: input.row)]
    end

    extend Pinky::BoundedContext
    exposes :park, to: :flows
  end

  module Street
    class Arrive < Pinky::Flow
      part Depot::Park
    end

    extend Pinky::BoundedContext
    exposes :arrive
  end

  # storefront (#320): it names the call and what this search gave it, since the other module may have a search of its own.
  def test_a_linked_module_s_file_names_the_call_that_its_search_left_inputs_out_of
    bounds = BOUNDS.with(inputs: 10)
    search = Internal::Search.run(Depot, Street, bounds:)
    checked = Contract::Check.new(modules: [Depot, Street], search:, proof: Internal::Proof.run(Depot, Street, bounds:, levels: search))
    depot, street = Contract.write([checked]).values

    assert_equal [[nil], [true]], [depot, street].map { |contract| contract.calls.map(&:in_part) }
    assert_equal [false, false], [depot, street].map { |contract| contract.search.exhausted }
    linked = depot.search.linked_in_part
    assert_equal [[Street.name, "arrive"]], linked.map { |call| [call.module, call.name] }
    assert_equal street.calls.first.inputs, linked.first.inputs
    assert_nil street.search.linked_in_part
    { ->(calls) { calls.clear } => /linked_in_part has no call/, ->(calls) { calls[0]["module"] = Depot.name } => /has a call of this module/,
      ->(calls) { calls[0]["inputs"] = [] } => /has a call with no input/, ->(calls) { calls << calls[0] } => /linked_in_part has an entry twice/,
      ->(calls) { calls[0]["inputs"].each { |input| input.merge!("tried" => [0], "given" => 1) } } => /arrive says that it was tried in part, and had no more inputs/ }.each do |edit, words|
      broken = edited(depot.to_s) { |held| edit.(held["search"]["linked_in_part"]) }
      assert_match(words, assert_raises(Contract::Unreadable) { Contract.read(broken, Depot.name) }.message)
    end
    [depot, street].each { |contract| assert_equal contract, Contract.read(contract.to_s, contract.module) }

    # storefront (#320): hand edits that can't be true, on the module's own call and on a linked one.
    { { "given" => 11 } => /was given more values than its limits allow/, { "tried" => [] } => /was given values, and none was tried/,
      { "tried" => [99] } => /has a tried value that its limits don't allow/ }.each do |edit, words|
      { depot => ->(held) { held["search"]["linked_in_part"] }, street => ->(held) { held["calls"] } }.each do |contract, calls|
        broken = edited(contract.to_s) { |held| calls.(held)[0]["inputs"][0].merge!(edit) }
        assert_match(words, assert_raises(Contract::Unreadable) { Contract.read(broken, contract.module) }.message)
      end
    end
    # storefront (#361): as many values as the limits allow is no hand edit. A field from 0 to 9 has ten.
    { depot => ->(held) { held["search"]["linked_in_part"] }, street => ->(held) { held["calls"] } }.each do |contract, calls|
      every = edited(contract.to_s) { |held| calls.(held)[0]["inputs"][0]["given"] = 10 }
      assert_equal [10], Contract.read(every, contract.module).then { |read| (read.search.linked_in_part || read.calls).first.inputs.first(1).map(&:given) }
    end
  end

  # A search that stops inside a call has noted what it leaves out of it, and nothing that it tried. So Pinky writes this,
  # and it is no hand edit.
  def test_a_call_that_the_search_stopped_in_is_read_with_nothing_tried
    bounds = BOUNDS.with(inputs: 10, states: 2)
    search = Internal::Search.run(Depot, Street, bounds:)
    street = Contract.write([Contract::Check.new(modules: [Street], search:, proof: Internal::Proof.run(Depot, Street, bounds:, levels: search))]).values.first

    assert_equal [[[], 5], [[], 5]], street.calls.first.inputs.map { |input| [input.tried, input.given] }
    assert_equal street, Contract.read(street.to_s, Street.name)
  end

  # The same two modules, where the call takes a plain id, so that it has more inputs once more exists.
  module Quay
    class Moored < Pinky::Event
      field :row, Integer
    end

    class Berth < Pinky::Aggregate
      field :row, Integer
      invariant("a berth has a number") { |berth| berth.row >= 0 }
      evolve { creates(Moored) { |event| new(row: event.row) } }
    end

    class Moor < Pinky::Operation
      creates Berth
      emits Moored
      input do
        field :row, Integer, min: 0, max: 9
        field :about, Pinky::Id
      end
      def decide(input) = [Moored.new(row: input.row)]
    end

    extend Pinky::BoundedContext
    exposes :moor, to: :flows
  end

  module River
    class Land < Pinky::Flow
      part Quay::Moor
    end

    extend Pinky::BoundedContext
    exposes :land
  end

  # The contracts of both, when only Quay has a lower inputs:, so that each has a search of its own.
  def quay_and_river(**bounds)
    { Quay => 5, River => 10_000 }.flat_map do |mod, inputs|
      bounded = Internal::Search::BOUNDS.with(inputs:, **bounds)
      search = Internal::Search.run(Quay, River, bounds: bounded)
      Contract.write([Contract::Check.new(modules: [mod], search:, proof: Internal::Proof.run(Quay, River, bounds: bounded, levels: search))]).to_a
    end.to_h
  end

  # Modules inside a module, as an app that loads its own files may have (RFC 0022).
  module Harbour
    module Pier
      class Tied < Pinky::Event
        field :row, Integer
      end

      class Ring < Pinky::Aggregate
        field :row, Integer
        evolve { creates(Tied) { |event| new(row: event.row) } }
      end

      class Tie < Pinky::Operation
        creates Ring
        emits Tied
        input { %i[row height].each { |name| field name, Integer, min: 0, max: 9 } }
        def decide(input) = [Tied.new(row: input.row)]
      end

      extend Pinky::BoundedContext
      exposes :tie, to: :flows
    end

    module Lane
      class ComeIn < Pinky::Flow
        part Pier::Tie
      end

      extend Pinky::BoundedContext
      exposes :come_in
    end
  end

  def test_a_linked_call_of_a_module_inside_another_one
    modules = [Harbour::Pier, Harbour::Lane]
    before, after = [100, 10].map do |inputs|
      modules.zip([inputs, 10_000]).flat_map do |mod, limit|
        bounds = BOUNDS.with(inputs: limit)
        search = Internal::Search.run(*modules, bounds:)
        Contract.write([Contract::Check.new(modules: [mod], search:, proof: Internal::Proof.run(*modules, bounds:, levels: search))]).to_a
      end.to_h
    end
    pier = after.fetch(Harbour::Pier.name)

    assert_equal [[Harbour::Lane.name, "come_in"]], pier.search.linked_in_part.map { |call| [call.module, call.name] }
    assert_equal pier, Contract.read(pier.to_s, pier.module)
    # The other module's file is found by that name: it says that the call is no other than before.
    said = Contract::Comparison.of_app(before, after).select { |change| change.where == "#{pier.module}: search: #{Harbour::Lane.name}.come_in" }
    assert_equal [:shown], said.map(&:kind)
    assert_match(/It has the same fields, with as many values/, said.first.message)
  end

  # RFC 0023: a higher bound alone loses no run. Here with what real searches write, for a call of a linked module.
  def test_a_linked_call_that_only_a_higher_bound_takes_over_the_limit_is_no_weakening
    { { steps: 1, per_kind: 2 } => { steps: 2, per_kind: 2 }, { steps: 3, per_kind: 1 } => { steps: 3, per_kind: 2 } }.each do |lower, higher|
      before, after = quay_and_river(**lower), quay_and_river(**higher)
      assert_equal [nil, [[River.name, "land"]]], [before, after].map { |app| app.fetch(Quay.name).search.linked_in_part&.map { |call| [call.module, call.name] } }
      assert_equal ["#{Quay.name}::Berth"], after.fetch(Quay.name).search.linked_in_part.first.inputs.last.kinds

      changes = Contract::Comparison.of_app(before, after)
      assert_empty changes.select { |change| change.kind == :weakening }.map(&:message)
      assert_includes changes.map { |change| [change.kind, change.where] }, [:shown, "#{Quay.name}: search: #{River.name}.land"]
    end
  end

  # The file as #298 writes it (format 1): what it remembers isn't lost, and the new one is of the current format.
  def test_a_file_of_format_1_gives_the_values_it_remembers
    old = File.read("#{SUPPORT}/port.format1.json").gsub(/"Port(?=[":])/, "\"#{Port.name}")
    assert_equal 1, Contract.read(old, Port.name).format

    # With the bounds that the file has.
    bounds = Internal::Search::BOUNDS
    now = contract(Port, bounds:, before: { Port.name => old })
    assert_equal [Contract::FORMAT, [1, 2, 4, 5], [8, 9]], [now.format, *now.calls.first.inputs.first.then { |seats| [seats.tried, seats.not_allowed] }]
    # And a file of the current format goes on remembering.
    assert_equal [8, 9], contract(Port, bounds:, before: { Port.name => now.to_s }).calls.first.inputs.first.not_allowed

    changes = Contract::Comparison.new(Contract.read(old, Port.name), now).changes
    assert_empty changes.select { |change| change.kind == :weakening }
  end

  def test_the_bounds_and_the_steps_covered_of_a_search_that_stopped
    whole = contract(Shop).search
    assert_equal [2, 1, 200_000, 10_000, "field_limits_and_samples", true, 2, nil], whole.deconstruct_keys(nil).values

    stopped = contract(Doors, bounds: BOUNDS.with(steps: 3, states: 2)).search
    assert_equal [2, false], [stopped.states, stopped.exhausted]
    assert_operator stopped.steps_covered, :<, 3
  end

  def test_an_operation_lists_its_own_id_among_its_inputs_and_the_status_it_needs
    shut = call(contract_with_saved_levels(Doors), "shut")

    assert_equal [["door_id", "Pinky::Id", "ContractTest::Doors::Door"]], shut.inputs.map { |input| [input.name, input.type, input.of] }
    assert_equal %w[invalid_input not_found shut_already], shut.refusals
    assert_equal [["the door's status allows it", ["open"]]], shut.guards.map { |guard| [guard.sentence, guard.statuses] }
    assert_equal %w[invalid_input], call(contract_with_saved_levels(Doors), "build").refusals
  end

  # #149: the caller's `rate` is used, until the look-up answers one.
  def test_a_flow_says_where_each_input_of_its_parts_comes_from
    before, after = [Shop, ShopThatAnswersTheRate].map { |mod| call(contract_with_saved_levels(mod), "checkout") }
    rate = ->(flow) { flow.parts.last.takes.find { |taken| taken.name == "rate" } }

    assert_equal ["caller", "rate", nil, nil], rate[before].deconstruct_keys(%i[from input part answer]).values
    assert_equal ["ContractTest::ShopThatAnswersTheRate::Lookup", nil, 1, "rate"], rate[after].deconstruct_keys(%i[from input part answer]).values
    assert_equal [%w[quote_id units rate], %w[quote_id units]], [before, after].map { |flow| flow.inputs.map(&:name) }
    # The rate it answers has no limit, and the part's has: so the part may refuse it.
    assert_equal [%w[invalid_input not_found], %w[invalid_input not_found invalid_input]], [before, after].map(&:refusals)
  end

  # RFC 0019: each value that the flow answers comes from the last part that gave it.
  def test_a_flow_says_where_each_of_its_answers_comes_from
    answered = ->(mod, name) { call(contract_with_saved_levels(mod), name).answered.map { |taken| [taken.name, taken.from.split("::").last, taken.input || [taken.part, taken.answer]] } }

    assert_equal [["merchant", "Lookup", [1, "merchant"]], ["order_id", "Place", [2, "order_id"]]], answered[Shop, "checkout"]
    # `Paint` answers the id it was given: the caller's, a bookmark's, or the one that `Build` made.
    assert_equal [["door_id", "caller", "door_id"]], answered[Paints, "again"]
    assert_equal [["door_id", "Follow", [1, "door_id"]]], answered[Paints, "twice"]
    assert_equal [["door_id", "Build", [1, "door_id"]]], answered[Paints, "fresh"]
    assert_nil call(contract_with_saved_levels(Paints), "build").answered
  end

  # RFC 0019: a part that changes an aggregate acts on the id it is given, and only one that creates gives a new one.
  def test_an_id_that_a_part_changes_keeps_the_place_it_came_from
    contract = contract_with_saved_levels(Paints)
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
      listed = call(contract_with_saved_levels(mod), "checkout").refusals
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
      text = contract_with_saved_levels(after).to_s.gsub("#{after.name}::", "#{before.name}::").sub("\"#{after.name}\"", "\"#{before.name}\"")
      changes = Contract::Comparison.new(contract_with_saved_levels(before), Contract.read(text, before.name)).changes

      assert_includes changes.select { |change| change.kind == :breaking }.map(&:message).join("\n"), "can now refuse with :invalid_input at more points", from
    end
  end

  # The kinds of change from one module's contract to another's, as if it were the same module at a later time. A finding
  # stops neither: these modules are only about what a call is refused with.
  def compared(before, after)
    was, now = [before, after].map { |mod| declared(mod) }
    text = now.to_s.gsub("#{after.name}::", "#{before.name}::").sub("\"#{after.name}\"", "\"#{before.name}\"")
    Contract::Comparison.new(was, Contract.read(text, before.name)).changes
  end

  # Each module is checked once in a test, which compares it in both directions. Never kept for another test.
  def declared(mod) = (@declared ||= {})[mod] ||= Contract::Declared.new(mod, check_with_saved_levels(mod), nil).contract

  def codes(*modules, &call) = modules.map { |mod| Pinky.from_empty { call.call(mod).refusal&.code } }
  def breaking?(changes) = changes.any? { |change| change.kind == :breaking }

  # A call that fails two guards gets the code of the first.
  def test_guards_of_two_codes_that_change_places_break
    eleven = ->(mod) { mod.make(n: 11) }
    three = ->(mod) { mod.make(n: 3) }
    # The contract has them in the order they are judged.
    assert_equal %w[small tiny not_three], call(declared(OverUnitsOver), "make").guards.map(&:sentence)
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
    [[TakeRate, RateTake], [TakeFill, FillTake], [TakeFillSeeRate, RateFillSeeTake]].each do |before, after|
      assert_equal %i[empty not_found], codes(before, after, &call)
      changes = compared(before, after)
      assert(changes.any? { |change| change.kind == :breaking && change.message.include?("changed places") }, after.name)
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

  # A new part asks more of an earlier part's answer than the flow did, wherever it is, so a call that went through is
  # refused (chirp, #328). Its twins ask as much, or less.
  def test_a_new_part_that_asks_more_of_an_answer_breaks
    priced = ->(price, other = 0) { ->(mod) { mod.checkout(quote_id: mod.offer(price:, other:).value[:quote_id]) } }
    one = ->(list) { assert_equal(1, list.size, list.inspect) && list.first }
    said = ->(after, before = Placed30) { compared(before, after).select { |change| change.message.match?(/its new part .*Near takes /) }.map { |change| "#{change.kind} #{change.message}" } }

    { Near5Placed => "price", PlacedNear5 => "price", NearOther5Placed => "other" }.each do |after, value|
      assert_equal [nil, :invalid_input], codes(Placed30, after, &priced[7, 7]), after.name
      assert_equal 1, said[after].size, after.name
      assert_includes said[after].first, "breaking its new part ContractTest::Placed30::Near takes #{value} from what ContractTest::Placed30::Look answers as #{value}, " \
                                         "and refuses one past max: 5, where the flow refused one past max: 30"
    end
    assert_equal [nil, :invalid_input], codes(Placed30, NearMin5Placed, &priced[3])
    assert_equal ["breaking its new part ContractTest::Placed30::Near takes price from what ContractTest::Placed30::Look answers as price, and refuses one past min: 5, which no part refused before"],
                 said[NearMin5Placed]
    assert_match(/\Abreaking .*Near takes price .*, and refuses one that isn't String, which no part refused before\z/, one[said[NearTextPlaced]])
    # A limit on another value says nothing of this one.
    assert_equal [nil, :invalid_input], codes(OtherPlaced30, NearPriceOtherPlaced30, &priced[40])
    assert_match(/\Abreaking .*Near takes price .*, and refuses one past max: 30, which no part refused before\z/, one[said[NearPriceOtherPlaced30, OtherPlaced30]])
    # Of two parts that asked for the price, the tighter one is what it had to fit.
    assert_equal [:invalid_input, :invalid_input, nil, :invalid_input], [*codes(Mid10Placed30, Mid10Near20Placed30, &priced[15]), *codes(Mid10Placed30, Near8Mid10Placed30, &priced[9])]
    assert_empty said[Mid10Near20Placed30, Mid10Placed30]
    assert_equal ["breaking its new part ContractTest::Mid10Placed30::Near takes price from what ContractTest::Mid10Placed30::Look answers as price, and refuses one past max: 8, where the flow refused one past max: 10"],
                 said[Near8Mid10Placed30, Mid10Placed30]

    # The same limit, or a looser one: no call that went through is refused.
    [Near30Placed, Near50Placed, PlacedNear50].each do |after|
      assert_equal [nil, nil], codes(Placed30, after, &priced[7, 7]), after.name
      assert_equal [:invalid_input, :invalid_input], codes(Placed30, after, &priced[40]), after.name
      assert_empty said[after], after.name
    end
    # The other way, a part is gone, and none is new.
    assert_empty breaking(Near5Placed, Placed30).grep(/its new part/)
  end

  # A new part that takes an id of a kind, from an earlier part's answer (#408). The line is there only when a call can
  # bring an id of another kind, and a real call shows it: the earlier part answers a plain id, or an id of another kind,
  # or a part between them answers a plain id in its place. When the earlier part answers an id of that kind, its contract
  # records no kind on what the new part takes, so no line is made.
  def test_a_new_part_that_takes_an_id_of_a_kind_breaks_only_when_another_kind_can_come
    note = ->(mod) { mod.write.value[:note_id] }
    kind = ->(before, after) { compared(before, after).select { |change| change.message.include?("isn't an id of") }.map { |change| "#{change.kind} #{change.message}" } }
    line = ->(from, answer) { "breaking its new part #{BanOnly.name}::CheckAccount takes account_id from what #{BanOnly.name}::#{from} answers as #{answer}, " \
                              "and refuses one that isn't an id of #{BanOnly.name}::Account, which no part refused before" }
    renamed = ->(changes, before) { changes.map { |one| one.gsub("#{before.name}::", "#{BanOnly.name}::") } }

    # A plain id from the caller: a note's id went through, and is now refused. An account's id still goes through.
    assert_equal [nil, :invalid_input], codes(BanOnly, BanChecked) { |mod| mod.banning(blockee_id: note[mod]) }
    assert_equal [nil, nil], codes(BanOnly, BanChecked) { |mod| mod.banning(blockee_id: mod.open.value[:account_id]) }
    assert_equal [line["AddBan", "blockee_id"]], kind[BanOnly, BanChecked]
    # An id of another kind: every call is refused now.
    assert_equal [nil, :invalid_input], codes(WriteOnly, WriteChecked, &:banning)
    assert_equal [line["Write", "note_id"]], renamed[kind[WriteOnly, WriteChecked], WriteOnly]
    # A part between them answers a plain id in the place of the account's.
    assert_equal [nil, :invalid_input], codes(RelayOnly, RelayChecked) { |mod| mod.banning(other_id: note[mod]) }
    assert_equal [line["Relay", "blockee_id"]], renamed[kind[RelayOnly, RelayChecked], RelayOnly]

    # The twin: the earlier part answers an id of an account. No call can bring another kind, and no line says so.
    assert_equal [nil, nil], codes(OpenOnly, OpenChecked, &:banning)
    assert_nil call(declared(OpenChecked), "banning").parts.last.takes.first.of
    assert_empty kind[OpenOnly, OpenChecked]
  end

  def test_what_a_part_asks_of_an_answer_is_recorded_only_when_it_could_fail
    asked = ->(mod) { call(contract_with_saved_levels(mod), "checkout").parts.last.takes.map { |taken| [taken.min, taken.max] } }
    assert_equal [[nil, 30], [nil, nil]], asked[From50To30]
    assert_equal [[nil, nil], [nil, nil]], asked[From10To30]
    # A bookmark's id may be of any kind, and the id that `Build` gives is a door's.
    twice, fresh = %w[twice fresh].map { |name| call(contract_with_saved_levels(Paints), name).parts.last.takes.first.of }
    assert_equal ["ContractTest::Paints::Door", nil], [twice, fresh]
  end

  # What the order keeps, or the code of a refusal, for `checkout` of a quote whose rate is 7.
  def kept(mod, **given)
    Pinky.from_empty do
      given = { quote_id: mod.make_quote.value[:quote_id], **given } unless given.key?(:first)
      answer = mod.checkout(**given)
      answer.ok? ? mod.show_order(order_id: answer.value[:order_id]).value.values_at(:rate, :units) : answer.refusal.code
    end
  end

  def breaking(before, after) = compared(before, after).select { |change| change.kind == :breaking }.map(&:message)

  # RFC 0019, "The cases that hold it", each with what a real call keeps.
  def test_a_value_of_a_flow_that_comes_from_somewhere_else_breaks_whichever_way_it_moves
    given = { rate: 3, units: 1 }
    assert_equal [[3, 1], :invalid_input], [kept(Merchant, **given), kept(MerchantAndRate, **given)]
    assert_equal [[3, 1], [7, 1]], [kept(AskedMerchant, **given), kept(AskedRate, **given)]
    assert_equal [[7, 1], [107, 1]], [kept(RaisedBetween, units: 1), kept(RaisedInPlace, units: 1)]
    assert_equal [[3, 5], [5, 3]], [kept(Straight, first: 3, second: 5), kept(Swapped, first: 3, second: 5)]

    [[Merchant, MerchantAndRate], [AskedMerchant, AskedRate], [RaisedBetween, RaisedInPlace], [Straight, Swapped]].each do |before, after|
      [[before, after], [after, before]].each do |was, now|
        assert(breaking(was, now).any? { |message| message.match?(/Place takes rate from .*, and it came from /) }, "#{was} to #{now}")
      end
    end
    assert(breaking(Merchant, MerchantAndRate).any? { |message| message.include?("the input rate is gone") })
  end

  def test_an_answer_of_a_flow_that_comes_from_a_later_part_breaks
    rate = lambda do |mod|
      Pinky.from_empty { mod.checkout(quote_id: mod.make_quote.value[:quote_id], units: 1).value[:rate] }
    end
    assert_equal [7, 207], [LateAside, LateInPlace].map(&rate)

    [[LateAside, LateInPlace], [LateInPlace, LateAside]].each do |before, after|
      assert(breaking(before, after).any? { |message| message.match?(/it answers rate from what .*, and it came from what /) }, after.name)
    end
  end

  # The control: `merchant` is new, and nothing takes it.
  def test_an_answer_that_moves_no_value_is_compatible
    assert_equal %i[compatible], compared(NoMerchant, AskedRate).map(&:kind)
  end

  # Every value comes from where it did, no refusal moved, and the order still keeps another rate.
  def test_parts_that_change_places_are_not_judged_when_no_value_and_no_refusal_moves
    assert_equal [[7, 1], [9, 1]], [kept(RateThenChange, units: 1), kept(ChangeThenRate, units: 1)]
    changes = compared(RateThenChange, ChangeThenRate)

    assert_includes changes.map(&:kind), :not_judged
    assert_empty changes.map(&:kind) - %i[not_judged shown]
  end

  # The code of `run` for a quote of this rate, whose thing is a door, a car or a quote.
  def run_code(mod, rate: 7, other: 7, thing: :door, shut: [], **given)
    Pinky.from_empty do
      door, car = mod.build_door.value[:door_id], mod.build_car.value[:car_id]
      mod.close_door(door_id: door) if shut.include?(:door)
      mod.close_car(car_id: car) if shut.include?(:car)
      quote = mod.make_quote(rate:, other:, thing: { door:, car: }.fetch(thing)).value[:quote_id]
      counts = { ship_count: 0, bill_count: 0, tax_count: 0, pack_count: 0, paint_count: 0, clean_count: 0, **given }
      takes = mod::Run.plan.input.fields.map(&:name)
      mod.run(**{ quote_id: quote, door_id: door, car_id: car, **counts }.slice(*takes)).refusal&.code
    end
  end

  # The flow's own list of codes is the same on both sides of each.
  def test_parts_that_ask_different_things_of_one_value_and_change_places_break
    calls = { [ShipBill, BillShip] => [{ rate: 20, ship_count: 9 }, %i[full invalid_input]], [BillShip, ShipBill] => [{ rate: 2, bill_count: 9 }, %i[full invalid_input]],
              [PaintClean, CleanPaint] => [{ thing: :door, paint_count: 9 }, %i[full invalid_input]] }
    calls.each do |(before, after), (given, codes)|
      assert_equal codes, [run_code(before, **given), run_code(after, **given)]
      [[before, after], [after, before]].each do |was, now|
        assert(breaking(was, now).any? { |message| message.include?("changed places") }, "#{was} to #{now}")
      end
    end
  end

  # The limits change in the same edit, so no limit is there on both sides (chirp, #260).
  def test_parts_that_change_places_break_when_their_limits_change_too
    given = { rate: 2, bill_count: 9 }
    { BillShipLooser => %i[invalid_input full], BillShipTighter => %i[invalid_input full] }.each do |after, codes|
      assert_equal codes, [run_code(ShipBill, **given), run_code(after, **given)]
      [[ShipBill, after], [after, ShipBill]].each do |was, now|
        assert(breaking(was, now).any? { |message| message.include?("changed places") }, "#{was} to #{now}")
      end
    end

    # The control: the limits alone.
    assert_equal %i[invalid_input invalid_input], [run_code(ShipBill, **given), run_code(ShipBillLooser, **given)]
    assert_empty breaking(ShipBill, ShipBillLooser)
  end

  # Each thing that a part can ask is a place of its own: a least, a most and a type.
  def test_each_thing_that_a_part_asks_of_a_value_can_change_places
    { [ShipBillFive, BillShipFive] => { rate: 2, bill_count: 9 }, [LeastPack, PackLeast] => { rate: 2, pack_count: 9 },
      [WholePack, PackWhole] => { pack_count: 9 } }.each do |(before, after), given|
      assert_equal %i[invalid_input full], [run_code(before, **given), run_code(after, **given)], after.name
      assert(breaking(before, after).any? { |message| message.include?("changed places") }, after.name)
    end
  end

  # One value is refused by the first part that asks the same of it: `Tax` never does.
  def test_the_first_part_that_asks_the_same_of_a_value_is_the_one_that_refuses_it
    assert_equal %i[invalid_input full], [BillPackTax, PackBillTax].map { |mod| run_code(mod, rate: 20, pack_count: 9) }
    assert(breaking(BillPackTax, PackBillTax).any? { |message| message.include?("changed places") })
  end

  # A machine's own guard refuses here, and a door that isn't there is refused before its status is looked at.
  def test_parts_whose_machines_refuse_break_when_a_call_gets_another_code
    far = ->(mod, given) { Thread.new { Pinky.from_empty { mod.public_send(:"build_#{given}").value.values.first } }.value }
    codes = [ShutLock, LockShut].map do |mod|
      car = far[mod, :car]
      Pinky.from_empty do
        door = mod.build_door.value[:door_id]
        mod.close_door(door_id: door)
        mod.run(quote_id: mod.make_quote(rate: 7, other: 7, thing: door).value[:quote_id], door_id: door, car_id: car).refusal.code
      end
    end

    assert_equal %i[full not_found], codes
    assert(breaking(ShutLock, LockShut).any? { |message| message.include?("changed places") })
  end

  # RFC 0025's table: a crossing of 3 with the tip, 5 in all. `takes` are the inputs of Sell, with the flow's name for each.
  # The ticket costs the first of them.
  def self.selling(takes, stamped: false)
    Module.new do
      sold = const_set(:Sold, Class.new(Pinky::Event) { field :cost, Integer })
      noted = const_set(:Noted, Class.new(Pinky::Event) { field :fare, Integer; field :total, Integer })
      ticket = const_set(:Ticket, Class.new(Pinky::Aggregate) { field :cost, Integer; evolve { creates(sold) { |event| new(cost: event.cost) } } })
      note = const_set(:Note, Class.new(Pinky::Aggregate) { evolve { creates(noted) { |_| new } } })
      stamp = const_set(:Seal, Class.new(Pinky::Aggregate) { evolve { creates(noted) { |_| new } } })
      const_set(:WriteReceipt, Class.new(Pinky::Operation) {
        creates note
        emits noted
        input { field :fare, Integer; field :total, Integer }
        define_method(:decide) { |input| [noted.new(fare: input.fare, total: input.total)] }
      })
      const_set(:Stamp, Class.new(Pinky::Operation) {
        creates stamp
        emits noted
        define_method(:decide) { |_input| [noted.new(fare: 0, total: 0)] }
      })
      const_set(:Sell, Class.new(Pinky::Operation) {
        creates ticket
        emits sold
        input { takes.each_key { |name| field name, Integer } }
        define_method(:decide) { |input| [sold.new(cost: input.public_send(takes.keys.first))] }
      })
      const_set(:Show, Class.new(Pinky::Operation) { reads ticket; answers :cost })
      receipt, sell, seal = %i[WriteReceipt Sell Stamp].map { |name| const_get(name) }
      const_set(:SellCrossing, Class.new(Pinky::Flow) { part receipt; part sell, **takes; part seal if stamped })
      extend Pinky::BoundedContext
      exposes :sell_crossing, :show
    end
  end

  Cents, Price, PriceOfTotal = selling({ cents: :fare }), selling({ price: :fare }), selling({ price: :total })
  CentsAndTip, Tip, Stamped = selling({ cents: :fare, tip: :total }), selling({ tip: :total }), selling({ cents: :fare }, stamped: true)

  # #263: a name that is gone can hide a value that moved, so it is breaking, and so is a part that is gone.
  def test_what_is_gone_from_a_flow_breaks_whatever_is_new_beside_it
    cost = ->(mod) { mod.show(ticket_id: mod.sell_crossing(fare: 3, total: 5).value[:ticket_id]).value[:cost] }
    { [Cents, Price] => [3, 3, "cents"], [Cents, PriceOfTotal] => [3, 5, "cents"], [CentsAndTip, Tip] => [3, 5, "cents"], [CentsAndTip, Cents] => [3, 3, "tip"] }
      .each do |(before, after), (was, now, gone)|
        assert_equal [was, now], [cost[before], cost[after]]
        assert(breaking(before, after).any? { |message| message.include?("Sell no longer takes #{gone}, which came from") }, "#{before} to #{after}")
      end
    assert_equal [3, 3], [cost[Stamped], cost[Cents]]
    assert(breaking(Stamped, Cents).any? { |message| message.match?(/\Aits part .+::Stamp is gone\z/) })

    # What is only new isn't.
    assert_empty breaking(Cents, CentsAndTip)
    assert_empty breaking(Cents, Stamped)
  end

  # A call that both holds and takes, then one that only holds. Both act on one item, so no input and no answer tells them apart.
  def self.reserving(kind)
    Module.new do
      added = const_set(:Added, Class.new(Pinky::Event))
      held, taken = %i[HeldUp TakenOut].map { |name| const_set(name, Class.new(Pinky::Event) { field :count, Integer }) }
      item = const_set(:Item, Class.new(Pinky::Aggregate) {
        field :held, Integer
        field :taken, Integer
        evolve do
          creates(added) { |_| new(held: 0, taken: 0) }
          on(held) { |state, event| state.with(held: state.held + event.count) }
          on(taken) { |state, event| state.with(taken: state.taken + event.count) }
        end
      })
      acting = ->(event) {
        Class.new(Pinky::Operation) {
          changes item
          emits event
          input { field :count, Integer }
          define_method(:decide) { |_item, input| [event.new(count: input.count)] }
        }
      }
      const_set(:Add, Class.new(Pinky::Operation) { creates item; emits added; define_method(:decide) { |_input| [added.new] } })
      const_set(:Show, Class.new(Pinky::Operation) { reads item; answers :held, :taken })
      hold, take = const_set(:Hold, acting[held]), const_set(:Take, acting[taken])
      const_set(:Reserve, kind == :flow ? Class.new(Pinky::Flow) { part hold; part take } : acting[held])
      extend Pinky::BoundedContext
      exposes :add, :reserve, :show
    end
  end

  ReserveFlow, ReserveOperation = reserving(:flow), reserving(:operation)

  # Found by storefront (#323): the same call no longer takes.
  def test_a_flow_that_becomes_an_operation_breaks_and_the_other_way_is_not_judged
    left = [ReserveFlow, ReserveOperation].map do |mod|
      id = mod.add.value[:item_id]
      mod.reserve(item_id: id, count: 3)
      mod.show(item_id: id).value
    end
    assert_equal [{ held: 3, taken: 3 }, { held: 3, taken: 0 }], left

    assert_equal %w[Hold Take], breaking(ReserveFlow, ReserveOperation).filter_map { |message| message[/\Aits part .+::(\w+) is gone\z/, 1] }
    assert_empty breaking(ReserveOperation, ReserveFlow)
    assert_equal %i[not_judged], compared(ReserveOperation, ReserveFlow).map(&:kind) - %i[shown compatible]
  end

  # The part is the same, and another of its answers is used.
  def test_a_value_that_comes_from_another_answer_of_the_same_part_breaks
    assert_equal [nil, :invalid_input], [ShipAlone, OtherRate].map { |mod| run_code(mod, rate: 7, other: 2) }
    assert(breaking(ShipAlone, OtherRate).any? { |message| message.match?(/Ship takes rate from what .* answers as other, and it came from what .* answers as rate/) })
  end

  # RFC 0025: a part that is gone is breaking. What comes from the renamed part reads as moved too, although a call does the same.
  def test_a_part_whose_operation_is_renamed_is_one_gone_and_one_new
    assert_equal [[7, 1], [7, 1]], [kept(MerchantAndRate, units: 1), kept(Renamed, units: 1)]
    changes = compared(MerchantAndRate, Renamed)

    assert_includes changes.select { |change| change.kind == :not_judged }.map(&:message).join, "its parts were"
    assert(breaking(MerchantAndRate, Renamed).any? { |message| message.match?(/\Aits part .+ is gone\z/) })
    assert_equal ["order_id"], breaking(MerchantAndRate, Renamed).filter_map { |message| message[/\Ait answers (\w+) from/, 1] }
  end

  # #221: no part moved, so nothing says that one did.
  def test_a_guard_of_a_part_that_is_gone_is_compatible_and_one_that_moved_breaks
    three = ->(mod) { mod.make(n: 3) }
    seven = ->(mod) { mod.make(n: 7) }
    eleven = ->(mod) { mod.make(n: 11) }
    assert_equal [:over, nil], codes(PartOverUnitsOver, PartUnitsOver, &three)
    [seven, eleven].each { |call| assert_equal %i[units units], codes(PartOverUnitsOver, PartUnitsOver, &call) }
    assert_equal %i[compatible], compared(PartOverUnitsOver, PartUnitsOver).map(&:kind).uniq

    # Checked twice here: a second check in one process gives the same contract.
    again = Contract::Declared.new(PartUnitsOverOver, check(PartUnitsOverOver), nil).contract
    assert_empty Contract::Comparison.new(declared(PartUnitsOverOver), Contract.read(again.to_s, PartUnitsOverOver.name)).changes
    assert breaking?(compared(PartOverUnitsOver, PartUnitsOverOver))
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
    contract = contract_with_saved_levels(Shop)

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
    assert_includes compared[ten, renamed[ShopThatAnswersTheRate]], [:breaking, "checkout"]
    assert_equal [[:weakening, "checkout"], [:compatible, "checkout"], [:compatible, "checkout"], [:compatible, "place"]], compared[ten, renamed[ShopOfTwenty]]
  end

  # RFC 0016: a limit that goes from 10 to 2, and then to 20.
  def test_a_value_that_a_limit_no_longer_allows_is_remembered_until_it_is_allowed_again
    under = ->(mod, text) { { mod.name => text.gsub("ContractTest::Shop\"", "#{mod.name}\"").gsub("ContractTest::ShopOfTwo\"", "#{mod.name}\"") } }
    ten = contract_with_saved_levels(Shop)
    two = contract_with_saved_levels(ShopOfTwo, before: under[ShopOfTwo, ten.to_s])
    units = input(two, "checkout", "units")
    assert_equal [[1, 2], [9, 10]], [units.tried, units.not_allowed]
    # Checked again, it still remembers.
    assert_equal two, contract_with_saved_levels(ShopOfTwo, before: { ShopOfTwo.name => two.to_s })

    twenty = input(contract_with_saved_levels(ShopOfTwenty, before: under[ShopOfTwenty, two.to_s]), "checkout", "units")
    assert_equal [[1, 2, 19, 20], nil], [twenty.tried, twenty.not_allowed]
    # With no file from before, there is nothing to remember.
    assert_nil input(contract_with_saved_levels(ShopOfTwo), "checkout", "units").not_allowed
  end

  # These aren't in a file under app/, so no value is recorded (RFC 0022): written_out_test.rb has those that are.
  def test_every_constant_has_its_name_and_only_one_written_out_under_app_its_value
    constants = contract_with_saved_levels(Printers).constants.to_h { |constant| [constant.name, constant.value] }

    assert_equal %w[BEDS CODES HOTEND_CAP_C NAME NOWHERE Printer::WIDTH RATIO Sizes::MOST], constants.keys
    assert_equal ["not written out in the code"], constants.values.uniq
  end

  def test_a_contract_reads_back_as_it_was_written
    [Shop, ShopThatSettles, Doors, Printers].each do |mod|
      contract = contract_with_saved_levels(mod)

      assert_equal contract, Contract.read(contract.to_s, mod.name)
    end
  end

  def test_a_level_from_a_later_version_is_read
    text = contract_with_saved_levels(Shop).to_s.sub('"level": "proved"', '"level": "blessed"')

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
  # The part of a spec, with a row of each kind (RFC 0016).
  SPEC = { "path" => "spec/Shop.tla", "files" => [{ "name" => "Shop.tla", "sha256" => "a" * 64 }],
           "rows" => [{ "group" => "action", "name" => "Buy", "status" => "done", "level" => "proved" }, { "group" => "action", "name" => "Pay", "status" => "open" }],
           "outside" => [], "not_compared" => [] }.freeze

  def test_a_file_that_cannot_be_read_is_an_error
    text = contract_with_saved_levels(Shop).to_s
    checkout = ->(&edit) { edited(text) { |held| edit[held["calls"][0]] } }
    units = ->(&edit) { checkout.() { |call| edit[call["inputs"][1]] } }
    taken = ->(**more) { checkout.() { |call| call["parts"][1]["takes"][0] = { "name" => "units" }.merge(more.transform_keys(&:to_s)) } }
    lookup = "ContractTest::Shop::Lookup"
    assert_equal text, edited(text) { |_| nil }

    {
      "" => //, "<<<<<<< HEAD\n#{text}" => //, text[0, text.size / 2] => //, "[]" => /the file isn't an object/, "\xFF" => /UTF-8/,
      edited(text) { |held| held["module"] = "Other" } => /of the module Other/, edited(text) { |held| held.delete("rules") } => /rules isn't a list/,
      edited(text) { |held| held["format"] = 4 } => /format 4,.* reads 1, 2 and 3\./, edited(text) { |held| held.delete("format") } => /format nil/,
      text.sub('"format": 3', '"format": 3.0') => /format 3.0,/,
      edited(text) { |held| held.merge!("format" => 2, "spec" => SPEC) } => /has spec/, checkout.() { |call| call["cost"] = 1 } => /has cost/,
      edited(text) { |held| held["spec"] = SPEC.merge("files" => []) } => /spec has no file/,
      edited(text) { |held| held["spec"] = SPEC.merge("files" => [{ "name" => "Shop.tla", "sha256" => "a1" }]) } => /a sha256 that isn't one/,
      edited(text) { |held| held["spec"] = SPEC.merge("rows" => SPEC["rows"].reverse) } => /rows isn't in order/,
      edited(text) { |held| held["spec"] = SPEC.merge("outside" => %w[b a]) } => /outside isn't in order/,
      edited(text) { |held| held["spec"] = SPEC.merge("rows" => [{ "group" => "action", "name" => "Buy", "status" => "done" }]) } => /level is missing/,
      edited(text) { |held| held["spec"] = SPEC.merge("rows" => [{ "group" => "action", "name" => "Buy", "status" => "open", "level" => "proved" }]) } => /a row has level/,
      edited(text) { |held| held["spec"] = SPEC.merge("rows" => [{ "group" => "action", "name" => "Buy", "status" => "half" }]) } => /status is half/,
      edited(text) { |held| held["rules"][0].delete("level") } => /level is missing/,
      edited(text) { |held| held["rules"] *= 2 } => /rules has an entry twice/, edited(text) { |held| held["calls"] *= 2 } => /calls has an entry twice/,
      units.() { |input| input["min"] = "1" } => /min isn't a whole number/, units.() { |input| input["min"] = nil } => /min isn't a whole number/,
      units.() { |input| input["min"] = 11 } => /min: above its max:/, units.() { |input| input.delete("tried") } => /doesn't say what was tried/,
      units.() { |input| input["tried"] = [1, "a"] } => /isn't Integer/, units.() { |input| input["not_allowed"] = ["a"] } => /isn't Integer/,
      units.() { |input| input["not_allowed"] = [3] } => /its limits allow/, units.() { |input| input["tried"] = [99] } => /a tried value that its limits don't allow/,
      checkout.() { |call| call["inputs"][0]["tried"] = [1] } => /has tried/,
      edited(text) { |held| held["calls"].find { |call| call["name"] == "place" }["inputs"][0]["tried"] = [1] } => /has tried/,
      edited(text) { |held| held["rules"][0]["level"] = "runtime" } => /doesn't say that the app accepts it/,
      edited(text) { |held| held["rules"][0]["accept"] = "searched" } => /doesn't say why/,
      edited(text) { |held| held["search"]["steps_covered"] = 9 } => /covers 9 steps of 2/, edited(text) { |held| held["search"].merge!("exhausted" => false, "steps_covered" => 2, "steps" => 2) && held["format"] = 1 } => /has inputs/,
      edited(text) { |held| held["search"].delete("inputs") } => /inputs is missing/,
      checkout.() { |call| call["in_part"] = false } => /in_part isn't true/, checkout.() { |call| call["in_part"] = true } => /doesn't say how many values it was given/,
      units.() { |input| input["given"] = 5 } => /has given/,
      # storefront (#320): bounds that no settings file can have, and a call in part with nothing to leave out.
      **%w[steps per_kind states inputs].to_h { |name| [edited(text) { |held| held["search"][name] = 0 }, /#{name} is below 1|covers 2 steps of 0/] },
      edited(text) { |held| held["search"]["steps_covered"] = -1 } => /steps_covered is below 0/,
      checkout.() { |call| call.replace(call.to_a.insert(3, ["in_part", true]).to_h.merge("inputs" => [], "parts" => [], "refusals" => ["invalid_input"])) } => /has no input/,
      taken.(from: "caller", input: "nothing") => /the flow doesn't have/,
      taken.(from: lookup, part: 9, answer: "merchant") => /isn't part 9/, taken.(from: "ContractTest::Shop::Place", part: 2, answer: "order_id") => /before it/,
      taken.(from: lookup, part: 1, answer: "rate") => /doesn't answer it/, taken.(from: lookup, part: 1, answer: "merchant", min: 2, max: 1) => /min: above its max:/,
      checkout.() { |call| call.delete("answered") } => /doesn't say where the answers of checkout come from.*\nNext: remove the file, and check again/m, checkout.() { |call| call["answered"].pop } => /doesn't name the flow's answers/,
      checkout.() { |call| call["answered"].reverse! } => /in their order/, checkout.() { |call| call["answered"][0]["part"] = 2 } => /isn't part 2/,
      checkout.() { |call| call["answered"][0]["max"] = 2 } => /has max/, checkout.() { |call| call["answered"][0]["answer"] = "rate" } => /doesn't answer it/,
      checkout.() { |call| call["answered"][0] = { "name" => "merchant", "from" => "caller", "input" => "nothing" } } => /the flow doesn't have/,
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
    text = contract_with_saved_levels(Shop).to_s
    rule = text.lines.find { |line| line.include?('"level": "proved"') }.chomp
    { "a second list of rules" => text.sub(/\n\}\n\z/, ",\n  \"rules\": []\n}\n"), "a second list of calls" => text.sub(/\n\}\n\z/, ",\n  \"calls\": []\n}\n"),
      "a second level" => text.sub('"level": "proved"', '"level": "runtime", "level": "proved"'), "a rule in a comment" => text.sub(rule, "/*#{rule}*/"),
      "a comment" => text.sub("\n", " // mine\n"), "another layout" => JSON.generate(JSON.parse(text)) }.each do |what, bytes|
      refute_equal text, bytes
      assert_raises(Contract::Unreadable, what) { Contract.read(bytes, Shop.name) }
    end
    # Git on Windows may write the lines so.
    assert_equal contract_with_saved_levels(Shop), Contract.read(text.gsub("\n", "\r\n"), Shop.name)
  end

  # Else a check would forget what the file remembers.
  def test_a_file_from_before_that_cannot_be_read_stops_the_writing
    assert_raises(Contract::Unreadable) { contract_with_saved_levels(Shop, before: { Shop.name => "{}" }) }
  end
end
