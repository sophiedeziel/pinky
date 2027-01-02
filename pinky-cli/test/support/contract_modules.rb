# frozen_string_literal: true

# The modules of ContractTest whose levels are saved (SavedLevels). A change to this file, also to a comment, needs them to be
# recorded again.
class ContractTest < Minitest::Test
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
      extend Pinky::BoundedContext
      exposes :make_quote, :checkout
      exposes :lookup, :place, to: :flows
    end
  end

  Shop = shop
  ShopThatAnswersTheRate = shop(rate: [:rate])
  ShopOfTwo = shop(most: 2)
  ShopOfTwenty = shop(most: 20)
  ShopThatSettles = shop(level: { accept: :searched, because: "it is only a trial" }, rule: proc { |order| order.units >= 1 && order.units.bit_length < 64 })
  ShopThatIsUnfollowed = shop(rule: proc { |order| order.units >= 1 && order.units.bit_length < 64 })

  # A flow of `Look`, which answers a rate and an id of any kind, then `parts`. `Ship` takes a rate of at least 5 and
  # `Bill` and `Tax` one of at most 10, and `Pack` any. `Tax` limits another value too. `Paint` and `Clean` take the id as that of a door and of a car. Each may be refused by a
  # guard too, and all with one code. `Shut` and `Lock` each have a machine that refuses with that code.
  def self.asking(parts, look: {}, least: 5, most: 10)
    Module.new do
      made = const_set(:Made, Class.new(Pinky::Event) { field :rate, Integer; field :other, Integer; field :thing, Pinky::Id })
      built = const_set(:Built, Class.new(Pinky::Event))
      used = const_set(:Used, Class.new(Pinky::Event))
      quote = const_set(:Quote, Class.new(Pinky::Aggregate) {
        field :rate, Integer
        field :other, Integer
        field :thing, Pinky::Id
        evolve { creates(made) { |event| new(**event.to_h) } }
      })
      const_set(:MakeQuote, Class.new(Pinky::Operation) {
        creates quote
        emits made
        input { field :rate, Integer; field :other, Integer; field :thing, Pinky::Id }
        define_method(:decide) { |input| [made.new(**input.to_h)] }
      })
      const_set(:Look, Class.new(Pinky::Operation) { reads quote; answers :rate, :other, :thing })
      { Ship: { min: least }, Bill: { max: most }, Tax: { max: most }, Pack: {} }.each do |name, limit|
        kind = const_set("#{name}ment", Class.new(Pinky::Aggregate) { evolve { creates(built) { |_| new } } })
        count = :"#{name.downcase}_count"
        const_set(name, Class.new(Pinky::Operation) {
          creates kind
          emits built
          input { field :rate, Integer, **limit; field count, Integer; field :other, Integer, max: 10 if name == :Tax }
          requires("there are few", refusal: :full) { |input| input.public_send(count) < 3 }
          define_method(:decide) { |_input| [built.new] }
        })
      end
      # These have no guard: `Least` asks for a rate of at least 5, and `Whole` for a number where the value is an id.
      { Least: [:rate, { min: least }], Whole: [:thing, {}] }.each do |name, (value, limit)|
        kind = const_set("#{name}Note", Class.new(Pinky::Aggregate) { evolve { creates(built) { |_| new } } })
        const_set(name, Class.new(Pinky::Operation) {
          creates kind
          emits built
          input { field value, Integer, **limit }
          define_method(:decide) { |_input| [built.new] }
        })
      end
      { Door: %i[Paint Shut], Car: %i[Clean Lock] }.each do |name, (change, close)|
        closed = const_set("#{name}Closed", Class.new(Pinky::Event))
        kind = const_set(name, Class.new(Pinky::Aggregate) {
          machine(:status, refusal: :full, accept: :runtime, because: "the search is too short for it") { on built, to: :open; on used, from: :open; on closed, from: :open, to: :closed }
          evolve { creates(built) { |_| new }; on(used); on(closed) }
        })
        const_set("Build#{name}", Class.new(Pinky::Operation) { creates kind; emits built; define_method(:decide) { |_input| [built.new] } })
        const_set("Close#{name}", Class.new(Pinky::Operation) { changes kind; emits closed; define_method(:decide) { |_, _| [closed.new] } })
        count = :"#{change.downcase}_count"
        const_set(change, Class.new(Pinky::Operation) {
          changes kind
          emits used
          input { field count, Integer }
          requires("there are few", refusal: :full) { |_, input| input.public_send(count) < 3 }
          define_method(:decide) { |_, _| [used.new] }
        })
        const_set(close, Class.new(Pinky::Operation) { changes kind; emits closed; define_method(:decide) { |_, _| [closed.new] } })
      end
      renames = { Look: look, Paint: { door_id: :thing }, Clean: { car_id: :thing } }
      all = [:Look, *parts].map { |name| [const_get(name), renames.fetch(name, {})] }
      const_set(:Run, Class.new(Pinky::Flow) { all.each { |one, names| part one, **names } })
      extend Pinky::BoundedContext
      exposes :make_quote, :build_door, :build_car, :close_door, :close_car, :run
    end
  end

  ShipBill, BillShip, PaintClean, CleanPaint, ShutLock, LockShut =
    [%i[Ship Bill], %i[Bill Ship], %i[Paint Clean], %i[Clean Paint], %i[Shut Lock], %i[Lock Shut]].map { |parts| asking(parts) }
  # `Bill` and `Tax` ask for the same rate, so only the first of them can refuse it. `Tax` still refuses the other value.
  BillPackTax, PackBillTax = [%i[Bill Pack Tax], %i[Pack Bill Tax]].map { |parts| asking(parts) }
  BillShipLooser, BillShipTighter, ShipBillLooser = asking(%i[Bill Ship], least: 3, most: 12), asking(%i[Bill Ship], least: 6, most: 9), asking(%i[Ship Bill], least: 3, most: 12)
  # At least 5 and at most 5: one number, and two things asked.
  ShipBillFive, BillShipFive = [%i[Ship Bill], %i[Bill Ship]].map { |parts| asking(parts, most: 5) }
  LeastPack, PackLeast, WholePack, PackWhole = [%i[Least Pack], %i[Pack Least], %i[Whole Pack], %i[Pack Whole]].map { |parts| asking(parts) }
  OtherRate = asking(%i[Ship], look: { rate: :other, other: :rate })
  ShipAlone = asking(%i[Ship])

  # A door that is shut only while it is open.
  module Doors
    extend Pinky::BoundedContext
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
    extend Pinky::BoundedContext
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
end
