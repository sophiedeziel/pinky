# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require "pinky/internal/proof"
require_relative "support/misdeclared"

# A part's `Pinky::Id` input takes the id of another part's aggregate (#136, #137).
class FlowSharedIdTest < Minitest::Test
  include Misdeclared

  Search = Pinky::Internal::Search

  module Customers
    extend Pinky::Module
    exposes :join, :close, :show_customer
    exposes :may_order, to: :flows

    class Joined < Pinky::Event
      field :orders, Integer
    end

    class Closed < Pinky::Event
    end

    class Customer < Pinky::Aggregate
      field :orders, Integer
      machine :status, refusal: :wrong_status do
        on Joined, to: :open
        on Closed, from: :open, to: :closed
      end

      evolve do
        creates(Joined) { |event| new(orders: event.orders) }
        on(Closed) { |customer, _| customer }
      end
    end

    class Join < Pinky::Operation
      creates Customer
      emits Joined
      def decide(_input) = [Joined.new(orders: 0)]
    end

    class Close < Pinky::Operation
      changes Customer
      emits Closed
      def decide(_customer, _input) = [Closed.new]
    end

    class ShowCustomer < Pinky::Operation
      reads Customer
      answers :status
    end

    # A read has no status guard (RFC 0004), so it writes its own.
    class MayOrder < Pinky::Operation
      reads Customer
      answers :orders

      requires("the customer is open", refusal: :closed) { |customer, _| customer.status == :open }
    end
  end

  module Regions
    extend Pinky::Module
    exposes :open_region
    exposes :current_rate, to: :flows

    class Opened < Pinky::Event
      field :rate, Integer
    end

    class Region < Pinky::Aggregate
      field :rate, Integer

      evolve { creates(Opened) { |event| new(rate: event.rate) } }
    end

    class OpenRegion < Pinky::Operation
      creates Region
      emits Opened
      input { field :rate, Integer, min: 0, max: 1 }
      def decide(input) = [Opened.new(rate: input.rate)]
    end

    class CurrentRate < Pinky::Operation
      reads Region
      answers :rate
    end
  end

  module Orders
    extend Pinky::Module
    exposes :checkout

    class Placed < Pinky::Event
      field :customer_id, Pinky::Id
      field :region_id, Pinky::Id
      field :rate, Integer
    end

    class Order < Pinky::Aggregate
      field :customer_id, Pinky::Id
      field :region_id, Pinky::Id
      field :rate, Integer

      evolve { creates(Placed) { |event| new(customer_id: event.customer_id, region_id: event.region_id, rate: event.rate) } }
    end

    class PlaceOrder < Pinky::Operation
      creates Order
      emits Placed
      input do
        field :customer_id, Pinky::Id
        field :region_id, Pinky::Id
        field :rate, Integer, min: 0, max: 1
      end

      def decide(input) = [Placed.new(customer_id: input.customer_id, region_id: input.region_id, rate: input.rate)]
    end

    class Checkout < Pinky::Flow
      part Customers::MayOrder
      part Regions::CurrentRate
      part PlaceOrder

      ensures("only an open customer orders", refusal: :closed) { |before, _after, _input| before.customer.status == :open }
    end
  end

  # A refund spread over two payments, and stock moved between two locations: two records of one kind, each part
  # given both ids.
  module Books
    extend Pinky::Module
    exposes :pay, :stock, :refund_across, :move

    class Paid < Pinky::Event
      field :cents, Integer
    end

    class Refunded < Pinky::Event
      field :cents, Integer
    end

    class Stocked < Pinky::Event
      field :units, Integer
    end

    class Moved < Pinky::Event
      field :units, Integer
    end

    class Payment < Pinky::Aggregate
      field :cents, Integer

      evolve do
        creates(Paid) { |event| new(cents: event.cents) }
        on(Refunded) { |payment, event| payment.with(cents: payment.cents - event.cents) }
      end

      invariant("a payment never refunds more than it took", refusal: :too_much) { |payment| payment.cents >= 0 }
    end

    class Location < Pinky::Aggregate
      field :units, Integer

      evolve do
        creates(Stocked) { |event| new(units: event.units) }
        on(Moved) { |location, event| location.with(units: location.units + event.units) }
      end

      invariant("a location never holds fewer than zero units", refusal: :too_few) { |location| location.units >= 0 }
    end

    class Pay < Pinky::Operation
      creates Payment
      emits Paid
      input { field :cents, Integer, min: 1, max: 2 }
      def decide(input) = [Paid.new(cents: input.cents)]
    end

    class Stock < Pinky::Operation
      creates Location
      emits Stocked
      input { field :units, Integer, min: 1, max: 2 }
      def decide(input) = [Stocked.new(units: input.units)]
    end

    class RefundShare < Pinky::Operation
      changes Payment
      emits Refunded
      input do
        field :first_id, Pinky::Id
        field :second_id, Pinky::Id
        field :cents, Integer, min: 1, max: 1
      end

      requires("the two payments are two", refusal: :same_payment) { |_, input| input.first_id != input.second_id }
      requires("the payment has that much", refusal: :too_much) { |payment, input| input.cents <= payment.cents }
      def decide(_payment, input) = [Refunded.new(cents: input.cents)]
    end

    class Take < Pinky::Operation
      changes Location
      emits Moved
      input do
        field :to_id, Pinky::Id
        field :units, Integer, min: 1, max: 1
      end

      requires("the units are there", refusal: :too_few) { |location, input| input.units <= location.units }
      def decide(_location, input) = [Moved.new(units: -input.units)]
    end

    class Put < Pinky::Operation
      changes Location
      emits Moved
      input do
        field :from_id, Pinky::Id
        field :to_id, Pinky::Id
        field :units, Integer, min: 1, max: 1
      end

      requires("the two locations are two", refusal: :same_location) { |_, input| input.from_id != input.to_id }
      def decide(_location, input) = [Moved.new(units: input.units)]
    end

    class RefundAcross < Pinky::Flow
      part RefundShare, payment_id: :first_id
      part RefundShare, payment_id: :second_id

      ensures("a refund is spread over two payments", refusal: :same_payment) do |_before, _after, input|
        input.first_id != input.second_id
      end
    end

    class Move < Pinky::Flow
      part Take, location_id: :from_id
      part Put, location_id: :to_id

      ensures("stock moves between two locations", refusal: :same_location) do |_before, _after, input|
        input.from_id != input.to_id
      end
    end
  end

  # tickoff's shape: a part that only reads another record, then a part that records its id.
  module Projects
    extend Pinky::Module
    exposes :start, :archive, :add_task, :add_unchecked

    class Started < Pinky::Event
    end

    class Archived < Pinky::Event
    end

    class Added < Pinky::Event
      field :project_id, Pinky::Id
    end

    class Project < Pinky::Aggregate
      field :name, String

      machine :status, refusal: :wrong_status do
        on Started, to: :active
        on Archived, from: :active, to: :archived
      end

      evolve do
        creates(Started) { new(name: "a") }
        on(Archived) { |project, _| project }
      end
    end

    class Task < Pinky::Aggregate
      field :project_id, Pinky::Id

      evolve { creates(Added) { |event| new(project_id: event.project_id) } }
    end

    class Start < Pinky::Operation
      creates Project
      emits Started
      def decide(_input) = [Started.new]
    end

    class Archive < Pinky::Operation
      changes Project
      emits Archived
      def decide(_project, _input) = [Archived.new]
    end

    class UseProject < Pinky::Operation
      reads Project
      answers :name

      requires("the project is active", refusal: :archived) { |project, _| project.status == :active }
    end

    # The same read without a guard of its own: nothing refuses it.
    class SeeProject < Pinky::Operation
      reads Project
      answers :name
    end

    class CreateTask < Pinky::Operation
      creates Task
      emits Added
      input { field :project_id, Pinky::Id }
      def decide(input) = [Added.new(project_id: input.project_id)]
    end

    class AddTask < Pinky::Flow
      part UseProject
      part CreateTask

      ensures("a task is added only to an active project", refusal: :archived) do |before, _after, _input|
        before.project.status == :active
      end
    end

    class AddUnchecked < Pinky::Flow
      part SeeProject, name: :seen
      part CreateTask
    end
  end

  def fields(flow) = flow.plan.input.fields.to_h { |field| [field.name, field.kind] }

  def test_a_later_part_takes_the_id_that_an_earlier_part_reads
    assert_equal({ customer_id: Customers.const_get(:Customer), region_id: Regions.const_get(:Region), order_id: nil }.except(:order_id),
                 fields(Orders::Checkout).compact)

    Pinky.from_empty do
      ann = Customers.join.value.fetch(:customer_id)
      west = Regions.open_region(rate: 1).value.fetch(:region_id)
      order = nil

      assert_predicate(Orders.checkout(customer_id: ann, region_id: west).tap { |answer| order = answer }, :ok?)
      refute_nil order.value.fetch(:order_id)
      assert_equal :invalid_input, Orders.checkout(customer_id: west, region_id: west).refusal.code

      Customers.close(customer_id: ann)
      assert_equal :closed, Orders.checkout(customer_id: ann, region_id: west).refusal.code
    end
  end

  # The same names in the other order: the input that records the id comes before the part whose aggregate it is.
  def test_an_earlier_input_takes_the_id_of_a_later_parts_aggregate
    made = Class.new(Pinky::Flow) do
      part Orders.const_get(:PlaceOrder)
      part Customers.const_get(:MayOrder)
      part Regions.const_get(:CurrentRate), rate: :rate_now
    end
    Orders.const_set(:ReadAfter, made)

    assert_equal Customers.const_get(:Customer), fields(made).fetch(:customer_id)
    assert_equal Regions.const_get(:Region), fields(made).fetch(:region_id)
  end

  def test_one_refund_over_two_payments_refuses_one_payment_twice
    assert_equal %i[first_id second_id cents], Books.const_get(:RefundAcross).plan.input.fields.map(&:name)

    Pinky.from_empty do
      first, second = [2, 2].map { |cents| Books.pay(cents:).value.fetch(:payment_id) }

      assert_predicate Books.refund_across(first_id: first, second_id: second, cents: 1), :ok?
      assert_equal :same_payment, Books.refund_across(first_id: first, second_id: first, cents: 1).refusal.code
    end
  end

  def test_stock_moves_between_two_locations
    Pinky.from_empty do
      shop, depot = [1, 1].map { |units| Books.stock(units:).value.fetch(:location_id) }

      assert_predicate Books.move(from_id: shop, to_id: depot, units: 1), :ok?
      assert_equal :too_few, Books.move(from_id: shop, to_id: depot, units: 1).refusal.code
      assert_equal :same_location, Books.move(from_id: depot, to_id: depot, units: 1).refusal.code
    end
  end

  # #84, the part that this covers: a flow checks another aggregate's status and writes nothing to it.
  def test_a_read_part_refuses_by_the_status_of_its_aggregate_and_writes_nothing
    Pinky.from_empty do
      project = Projects.start.value.fetch(:project_id)
      assert_predicate Projects.add_task(project_id: project), :ok?
      assert_equal 1, events_of(project)

      Projects.archive(project_id: project)

      assert_equal :archived, Projects.add_task(project_id: project).refusal.code
      assert_equal 2, events_of(project) # Started and Archived: no check wrote one
    end
  end

  # #84, the part that it doesn't: the machine's status guard isn't a read's (RFC 0004), so the read writes its own.
  def test_a_read_part_has_no_status_guard_from_the_machine
    Pinky.from_empty do
      project = Projects.start.value.fetch(:project_id)
      Projects.archive(project_id: project)

      assert_predicate Projects.add_unchecked(project_id: project), :ok?
    end
  end

  def events_of(id)
    size = nil
    Pinky::Internal::Current.transaction(Pinky::Internal::Current.store) do |transaction|
      size = transaction.load(id).size
      Pinky::Internal::Answer.new(value: {})
    end
    size
  end

  def test_the_search_plays_the_shared_ids_and_finds_nothing
    { [Customers, Regions, Orders] => Orders.const_get(:Checkout), [Projects] => Projects.const_get(:AddTask) }.each do |modules, flow|
      result = Search.run(*modules, bounds: Search::BOUNDS.with(steps: 4))

      assert_empty result.findings.map(&:message)
      assert_includes result.accepted, flow
    end
    result = Search.run(Books, bounds: Search::BOUNDS.with(steps: 3))

    assert_empty result.findings.map(&:message)
    assert_equal [Books.const_get(:Move), Books.const_get(:RefundAcross)], result.accepted.sort_by(&:name)
  end

  # A rule of the flow that one payment given twice breaks: the run that the search finds gives it twice.
  def test_a_finding_names_the_shared_values
    mod = Module.new do
      extend Pinky::Module
      exposes :pay, :spread

      paid = const_set(:Paid, Class.new(Pinky::Event) { field :cents, Integer })
      noted = const_set(:Noted, Class.new(Pinky::Event) { field :other_id, Pinky::Id })
      payment = const_set(:Payment, Class.new(Pinky::Aggregate) do
        field :cents, Integer

        evolve do
          creates(paid) { |event| new(cents: event.cents) }
          on(noted) { |one, _| one }
        end
      end)
      const_set(:Pay, Class.new(Pinky::Operation) do
        creates payment
        emits paid
        input { field :cents, Integer, min: 1, max: 1 }
        define_method(:decide) { |input| [paid.new(cents: input.cents)] }
      end)
      note = const_set(:Note, Class.new(Pinky::Operation) do
        changes payment
        emits noted
        input { field :second_id, Pinky::Id }
        define_method(:decide) { |_, input| [noted.new(other_id: input.second_id)] }
      end)
      const_set(:Spread, Class.new(Pinky::Flow) do
        part note, payment_id: :first_id
        part note, payment_id: :second_id

        ensures("the first payment names another one") { |_before, _after, input| input.first_id != input.second_id }
      end)
    end
    self.class.const_set(:Spreading, mod)
    finding, *others = Search.run(mod).findings

    assert_empty others
    values = finding.run.steps.last.values
    assert_equal %i[first_id second_id], values.keys
    assert_equal values[:first_id], values[:second_id]
    assert_equal :violation, finding.run.replay.last.verdict
  end

  # The creation is only offered to flows, so the proof's counterexample goes through Checkout (#114), and says what the
  # replay did (#127).
  def test_a_counterexample_through_a_flow_names_the_shared_id
    mod = Module.new do
      extend Pinky::Module
      exposes :join, :sign_up
      exposes :record, to: :flows

      joined = const_set(:Joined, Class.new(Pinky::Event))
      signed = const_set(:Signed, Class.new(Pinky::Event) do
        field :member_id, Pinky::Id
        field :seats, Integer
      end)
      member = const_set(:Member, Class.new(Pinky::Aggregate) do
        field :seats, Integer
        evolve { creates(joined) { new(seats: 0) } }
      end)
      seat = const_set(:Seat, Class.new(Pinky::Aggregate) do
        field :member_id, Pinky::Id
        field :seats, Integer

        evolve { creates(signed) { |event| new(member_id: event.member_id, seats: event.seats) } }
        invariant("at most 3 seats") { |one| one.seats <= 3 }
      end)
      const_set(:Join, Class.new(Pinky::Operation) do
        creates member
        emits joined
        define_method(:decide) { |_| [joined.new] }
      end)
      check = const_set(:Check, Class.new(Pinky::Operation) do
        reads member
        answers :seats
      end)
      record = const_set(:Record, Class.new(Pinky::Operation) do
        creates seat
        emits signed
        input do
          field :member_id, Pinky::Id
          field :seats, Integer, min: 1, max: 5
        end
        define_method(:decide) { |input| [signed.new(member_id: input.member_id, seats: input.seats)] }
      end)
      const_set(:SignUp, Class.new(Pinky::Flow) do
        part check, seats: :taken
        part record
      end)
    end
    self.class.const_set(:Seating, mod)
    claim = Pinky::Internal::Proof.run(mod).claims.find { |one| one.rule.sentence == "at most 3 seats" }
    finding = claim.steps.flat_map(&:findings).first

    assert_equal :counterexample, finding.kind
    assert_equal mod.const_get(:Member), finding.run.steps.last.values.fetch(:member_id).kind
    assert_equal finding.run.replay.last.message, finding.message
  end

  def test_two_aggregates_under_one_name_take_two_separate_values
    made = Class.new(Pinky::Flow) do
      part Customers.const_get(:MayOrder), customer_id: :id
      part Regions.const_get(:CurrentRate), region_id: :id
    end
    Orders.const_set(:TwoKinds, made)

    error = assert_misdeclared { made.plan }
    assert_match(/Next: rename one of them, such as region_id: :another_name: they are two aggregates, so the flow takes two separate values\./,
                 error.message)
  end

  def test_two_limits_under_one_name_say_what_a_rename_does
    other = Class.new(Pinky::Flow) do
      part Books.const_get(:Pay)
      part Books.const_get(:RefundShare)
    end
    Books.const_set(:OtherLimits, other)

    error = assert_misdeclared { other.plan }
    assert_match(/Next: if both parts mean one value, give it the same type and limits in both\. If they mean two, rename one, such as cents: :another_name, and the flow takes two separate values\./,
                 error.message)
  end
end
