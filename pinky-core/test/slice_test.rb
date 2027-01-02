# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky"
require "pinky/internal/slice"
require_relative "support/misdeclared"

# What a spec of an aggregate holds, from the declarations (RFC 0016, "Exporting a slice", #177).
class SliceTest < Minitest::Test
  include Misdeclared

  Slice = Pinky::Internal::Slice
  Given = Slice::Given
  Answered = Slice::Answered
  Id = Pinky::Id

  # Declares modules with the least that makes them whole. Every block and method that an app would write raises, so each
  # test also shows that a slice runs none of them.
  class App
    RAN = "code of the app ran"

    attr_reader :modules

    # A class is found through its module's name, so each app gets a constant.
    def initialize
      @home = SliceTest.const_set(:"App#{SliceTest.constants.size}", Module.new)
      @modules = []
    end

    def mod(name, exposes: [], to_flows: [])
      @modules << @home.const_set(name, Module.new)
      @modules.last.module_eval do
        extend Pinky::BoundedContext
        exposes(*exposes) if exposes.any?
        exposes(*to_flows, to: :flows) if to_flows.any?
      end
      @modules.last
    end

    # The aggregate and its two events, all with the same fields.
    def aggregate(mod, name, **fields)
      made, changed = %w[Made Changed].map do |done|
        mod.const_set(:"#{name}#{done}", Class.new(Pinky::Event) { fields.each { |field, type| field(field, type) } })
      end
      mod.const_set(name, Class.new(Pinky::Aggregate) do
        fields.each { |field, type| field(field, type) }
        invariant("never negative") { |_| raise RAN }
        evolve do
          creates(made) { |_| raise RAN }
          on(changed) { |_, _| raise RAN }
        end
      end)
    end

    def operation(mod, name, verb, kind, input: {}, answers: [])
      event = mod.const_get("#{kind.name.split("::").last}#{verb == :creates ? "Made" : "Changed"}") unless verb == :reads
      answers = kind.fields.map(&:name) if verb == :reads && answers.empty?
      mod.const_set(name, Class.new(Pinky::Operation) do
        public_send(verb, kind)
        input { input.each { |field, type| field(field, type) } }
        requires("it may happen", refusal: :no) { |*| raise RAN }
        answers(*answers) if answers.any?
        next unless event

        emits event
        ensures("it is counted once") { |*| raise RAN }
        define_method(:decide) { |*| raise RAN }
      end)
    end

    # Each part is an operation, or an operation with its renames.
    def flow(mod, name, *parts)
      mod.const_set(name, Class.new(Pinky::Flow) do
        parts.each { |operation, renames| part(operation, **renames.to_h) }
        ensures("it is counted once") { |_, _, _| raise RAN }
      end)
    end

    def slice(aggregate) = Slice.of(aggregate, @modules)
  end

  def setup = @app = App.new

  def flows(slice) = slice.flows.map(&:flow)
  def outside(slice) = slice.outside.to_h { |other| [other.aggregate, other.held] }
  def callable(slice) = slice.operations.to_h { |found| [found.operation, found.callable] }
  def parts(slice, flow) = slice.flows.find { |found| found.flow == flow }.parts

  # Passes sells rides, and Crossings boards with them, by the flows that a test adds. `exposed` are those anyone may call.
  def ferry(*exposed)
    @passes = @app.mod(:Passes, exposes: %i[issue show_pass], to_flows: %i[use_rides check_pass])
    @pass = @app.aggregate(@passes, :Pass, rides: Integer)
    @issue = @app.operation(@passes, :Issue, :creates, @pass)
    @use_rides = @app.operation(@passes, :UseRides, :changes, @pass, input: { rides: Integer })
    @check_pass = @app.operation(@passes, :CheckPass, :reads, @pass)
    @show_pass = @app.operation(@passes, :ShowPass, :reads, @pass)
    @crossings = @app.mod(:Crossings, exposes: [:schedule, *exposed])
    @sailing = @app.aggregate(@crossings, :Sailing, aboard: Integer)
    @schedule = @app.operation(@crossings, :Schedule, :creates, @sailing)
    @board = @app.operation(@crossings, :Board, :changes, @sailing, input: { passengers: Integer })
  end

  def test_a_flow_of_another_module_that_changes_the_aggregate_is_in_the_slice
    ferry :board_with_pass
    boards = @app.flow(@crossings, :BoardWithPass, [@use_rides, { rides: :passengers }], @board)
    slice = @app.slice(@pass)

    assert_equal [@pass], slice.aggregates
    assert_equal [[boards, false, true]], slice.flows.map { |flow| [flow.flow, flow.own, flow.callable] }
    assert_equal({ @sailing => false }, outside(slice))
  end

  def test_a_flow_of_another_module_that_changes_only_its_own_aggregates_is_not
    ferry
    @app.flow(@crossings, :BoardTwice, @board, [@board, { passengers: :more }])

    assert_empty @app.slice(@pass).flows
    assert_empty @app.slice(@pass).outside
  end

  # storefront's HoldOwed: it reads an order, and writes only a payment. Sales declares it, so the slice of what it reads
  # has it, whole (RFC 0016, "Flows"). Without that, no spec could judge its rule.
  def hold_owed
    @payments = @app.mod(:Payments, to_flows: %i[hold check_hold])
    @payment = @app.aggregate(@payments, :Payment, cents: Integer)
    @hold = @app.operation(@payments, :Hold, :creates, @payment, input: { cents: Integer })
    @check_hold = @app.operation(@payments, :CheckHold, :reads, @payment)
    @sales = @app.mod(:Sales)
    @order = @app.aggregate(@sales, :Order, owed: Integer)
    @counter = @app.aggregate(@sales, :Counter, last: Integer)
    @owed_now = @app.operation(@sales, :OwedNow, :reads, @order)
    @last_number = @app.operation(@sales, :LastNumber, :reads, @counter)
  end

  def test_a_flow_that_reads_its_own_module_and_writes_only_another_is_whole_where_it_is_declared
    hold_owed
    holds = @app.flow(@sales, :HoldOwed, [@owed_now, { owed: :cents }], @hold)
    of_order = @app.slice(@order)
    of_payment = @app.slice(@payment)

    assert_equal [[holds, true]], of_order.flows.map { |flow| [flow.flow, flow.own] }
    assert of_order.whole?(of_order.flows.first)
    assert_equal({ @payment => true }, outside(of_order))
    assert_equal [@owed_now], of_order.operations.map(&:operation)
    assert_equal holds.postconditions, of_order.rules[holds]
    assert_equal [[holds, false]], of_payment.flows.map { |flow| [flow.flow, flow.own] }
    refute of_payment.whole?(of_payment.flows.first)
    assert_empty @app.slice(@counter).flows, "it doesn't touch the counter"
  end

  # Its twins: the same reads, in a flow that writes nothing, and in one that another module declares.
  def test_a_flow_that_writes_nothing_is_in_no_slice
    hold_owed
    @app.flow(@sales, :LookAtBoth, @owed_now, @check_hold)

    assert_empty [@order, @payment, @counter].flat_map { |kind| @app.slice(kind).flows }
    assert_empty @app.slice(@order).outside
  end

  def test_another_modules_flow_that_only_reads_the_aggregate_is_left_out
    hold_owed
    @sales.exposes(:owed_now, to: :flows)
    desk = @app.mod(:Desk)
    @app.flow(desk, :HoldOwed, [@owed_now, { owed: :cents }], @hold)

    assert_empty @app.slice(@order).flows
    assert_empty @app.slice(@order).outside
  end

  # It is one flow of both slices, so each has both aggregates, as with a flow that writes them.
  def test_such_a_flow_links_the_aggregates_that_it_reads
    hold_owed
    @app.flow(@sales, :HoldOwed, [@owed_now, { owed: :cents }], @hold)
    assert_equal [@order], @app.slice(@order).aggregates

    numbered = @app.flow(@sales, :HoldNumbered, @last_number, [@owed_now, { owed: :cents }], @hold)
    [@order, @counter].each do |kind|
      slice = @app.slice(kind)
      assert_equal [@counter, @order], slice.aggregates
      assert_includes flows(slice), numbered
    end
  end

  # A flow that writes its own module's too is in the slice of that one, whole, and that is enough.
  def test_a_flow_that_writes_its_own_module_too_stays_out_of_what_it_reads
    hold_owed
    take_number = @app.operation(@sales, :TakeNumber, :changes, @counter)
    holds = @app.flow(@sales, :HoldNext, [@owed_now, { owed: :cents }], take_number, @hold)

    assert_empty @app.slice(@order).flows
    assert_equal [holds], flows(@app.slice(@counter))
    assert @app.slice(@counter).whole?(@app.slice(@counter).flows.first)
  end

  # RFC 0016: "every operation and flow that writes it", which is narrower than #186's "touch".
  # The read itself is there, since the spec that has the flow uses it from this one (chirp's CheckNoBlock).
  def test_another_modules_flow_that_only_reads_is_left_out_and_its_read_is_not
    ferry
    @app.flow(@crossings, :BoardChecked, @check_pass, @board)
    slice = @app.slice(@pass)

    assert_empty slice.flows
    assert_empty slice.outside
    assert_equal({ @check_pass => false, @issue => true, @use_rides => false }, callable(slice))
  end

  # Its twin.
  def test_a_read_that_no_flow_uses_is_left_out
    ferry

    assert_equal [@issue, @use_rides], @app.slice(@pass).operations.map(&:operation)
  end

  # Its twin: from the aggregate that the same flow writes, the one it reads comes in, by point 3 of the RFC's list.
  def test_what_a_flow_reads_comes_in_with_what_it_writes
    ferry
    checked = @app.flow(@crossings, :BoardChecked, @check_pass, @board)
    slice = @app.slice(@sailing)

    assert_equal [checked], flows(slice)
    assert_equal({ @pass => true }, outside(slice))
    assert_equal [false, true], parts(slice, checked).map(&:inside)
  end

  def test_a_read_that_is_a_part_brings_in_an_aggregate_of_the_same_module
    ferry
    timetable = @app.aggregate(@crossings, :Timetable, sailings: Integer)
    look = @app.operation(@crossings, :LookUp, :reads, timetable)
    print = @app.operation(@crossings, :Print, :creates, timetable)
    assert_equal [@sailing], @app.slice(@sailing).aggregates, "without a flow, nothing links the two"

    @app.flow(@crossings, :BoardListed, look, @board)
    slice = @app.slice(@sailing)

    assert_equal [@sailing, timetable], slice.aggregates
    assert_equal [@board, look, print, @schedule], slice.operations.map(&:operation)
    assert_equal [timetable], @app.slice(timetable).aggregates, "the flow doesn't write the timetable"
  end

  # One flow links the ship to the quay, and another the quay to the crane: "until nothing new comes".
  def test_flows_are_followed_until_nothing_new_comes
    harbour = @app.mod(:Harbour)
    ship, quay, crane = %i[Ship Quay Crane].map { |name| @app.aggregate(harbour, name, used: Integer) }
    load, dock, lift = { Load: ship, Dock: quay, Lift: crane }.map { |name, kind| @app.operation(harbour, name, :changes, kind) }
    arrive = @app.flow(harbour, :Arrive, load, dock)
    assert_equal [quay, ship], @app.slice(ship).aggregates, "no flow leads to the crane yet"

    unload = @app.flow(harbour, :Unload, dock, lift)
    assert_equal [crane, quay, ship], @app.slice(ship).aggregates
    assert_equal [arrive, unload], flows(@app.slice(ship))
  end

  # The flow is nobody's in Crossings, and it is still what links two of its aggregates.
  def test_another_modules_flow_links_two_aggregates_of_this_one
    tours = @app.mod(:Tours)
    ferry = @app.mod(:Harbour, to_flows: %i[load dock])
    ship, quay = %i[Ship Quay].map { |name| @app.aggregate(ferry, name, used: Integer) }
    load = @app.operation(ferry, :Load, :changes, ship)
    dock = @app.operation(ferry, :Dock, :changes, quay)
    @app.flow(tours, :Tour, load, dock)

    assert_equal [quay, ship], @app.slice(ship).aggregates
    assert_empty @app.slice(ship).outside
  end

  def test_an_operation_that_is_only_a_part_is_there_and_not_callable
    ferry
    @app.flow(@crossings, :BoardWithPass, [@use_rides, { rides: :passengers }], @board)

    assert_equal({ @issue => true, @use_rides => false }, callable(@app.slice(@pass)), "exposed to flows only")
    assert_equal({ @board => false, @schedule => true }, callable(@app.slice(@sailing)), "not exposed at all")
  end

  def test_a_read_is_there_only_as_a_part
    ferry
    @app.flow(@crossings, :BoardWithPass, @check_pass, [@use_rides, { rides: :passengers }], @board)

    assert_equal [@check_pass, @issue, @use_rides], @app.slice(@pass).operations.map(&:operation)
  end

  def test_a_flow_that_nobody_may_call_is_there_and_says_so
    ferry :board_with_pass
    @app.flow(@crossings, :BoardQuietly, @board)
    @app.flow(@crossings, :BoardWithPass, @use_rides, @board)

    assert_equal [false, true], @app.slice(@sailing).flows.map(&:callable)
  end

  def test_the_parts_of_a_flow_that_are_inside_and_outside
    ferry
    boards = @app.flow(@crossings, :BoardWithPass, [@use_rides, { rides: :passengers }], @board)
    of_pass = @app.slice(@pass)
    of_sailing = @app.slice(@sailing)

    assert_equal [[@use_rides, true], [@board, false]], parts(of_pass, boards).map { |part| [part.operation, part.inside] }
    assert_equal [[@use_rides, false], [@board, true]], parts(of_sailing, boards).map { |part| [part.operation, part.inside] }
    # Crossings declares the flow, so its spec has the passes too, and the flow whole. The spec of Passes has half of it.
    assert_equal [true, false], [of_sailing, of_pass].map { |slice| slice.whole?(slice.flows.first) }
    assert_equal [true, false], [of_sailing.holds?(@pass), of_pass.holds?(@sailing)]
  end

  # RFC 0016's Lookup and Place: the rate that is stored comes from what a read answered (#151).
  def shop
    @sales = @app.mod(:Sales)
    quote = @app.aggregate(@sales, :Quote, rate: Integer)
    @order = @app.aggregate(@sales, :Order, rate: Integer)
    @lookup = @app.operation(@sales, :Lookup, :reads, quote)
    @place = @app.operation(@sales, :Place, :creates, @order, input: { rate: Integer, units: Integer }, answers: [:rate])
    @raise = @app.operation(@sales, :Raise, :changes, @order, input: { rate: Integer })
  end

  def test_a_reads_answer_reaches_a_later_part
    shop
    checkout = @app.flow(@sales, :Checkout, [@lookup, { rate: :quoted }], [@place, { rate: :quoted }])
    takes = parts(@app.slice(@order), checkout).map(&:takes)

    assert_equal [{ quote_id: Given.new(name: :quote_id) },
                  { rate: Answered.new(at: 0, name: :rate), units: Given.new(name: :units) }], takes
  end

  def test_an_answer_under_another_name_reaches_nothing
    shop
    checkout = @app.flow(@sales, :Checkout, [@lookup, { rate: :quoted }], @place)

    assert_equal Given.new(name: :rate), parts(@app.slice(@order), checkout).last.takes[:rate]
  end

  def test_the_last_answer_under_a_name_is_the_one_taken
    shop
    checkout = @app.flow(@sales, :Checkout, @lookup, [@lookup, { quote_id: :other_id }], @place, @raise)
    takes = parts(@app.slice(@order), checkout).map(&:takes)

    assert_equal Answered.new(at: 1, name: :rate), takes[2][:rate]
    assert_equal({ order_id: Answered.new(at: 2, name: :order_id), rate: Answered.new(at: 2, name: :rate) }, takes[3])
  end

  def test_an_id_that_a_part_changes_still_comes_from_the_caller
    shop
    twice = @app.flow(@sales, :RaiseTwice, @raise, [@raise, { rate: :more }])

    assert_equal [Given.new(name: :order_id)] * 2, parts(@app.slice(@order), twice).map { |part| part.takes[:order_id] }
  end

  # What is given is exactly what the flow asks its caller for, so none is missed and none is made up.
  def test_what_is_given_is_the_flows_input
    shop
    checkout = @app.flow(@sales, :Checkout, @lookup, [@lookup, { quote_id: :other_id }], @place, @raise)
    given = parts(@app.slice(@order), checkout).flat_map { |part| part.takes.values.grep(Given).map(&:name) }

    assert_equal checkout.plan.input.fields.map(&:name), given.uniq
  end

  # Modules of one aggregate and one operation each, which a flow of any other may use.
  def one_each(*names)
    names.map do |name|
      mod = @app.mod(:"#{name}s", to_flows: [:"use_#{name.downcase}"])
      kind = @app.aggregate(mod, name, uses: Integer)
      [mod, kind, @app.operation(mod, :"Use#{name}", :changes, kind)]
    end
  end

  # tickoff's People and Projects.
  def test_two_modules_that_use_each_other
    (people, person, use_person), (projects, project, use_project) = one_each(:Person, :Project)
    signs_up = @app.flow(people, :SignUp, use_person, use_project)
    creates = @app.flow(projects, :Create, use_project, use_person)

    of_person = @app.slice(person)
    of_project = @app.slice(project)
    assert_equal({ creates => false, signs_up => true }, of_person.flows.to_h { |flow| [flow.flow, flow.own] })
    assert_equal({ creates => true, signs_up => false }, of_project.flows.to_h { |flow| [flow.flow, flow.own] })
    assert_equal [{ project => true }, { person => true }], [of_person, of_project].map { |slice| outside(slice) }
    assert_equal [[person], [project]], [of_person, of_project].map(&:aggregates)
  end

  def test_only_one_of_two_modules_uses_the_other
    (people, person, use_person), (_, project, use_project) = one_each(:Person, :Project)
    @app.flow(people, :SignUp, use_person, use_project)

    assert_equal [{ project => true }, { person => false }], [person, project].map { |kind| outside(@app.slice(kind)) }
  end

  def test_a_chain_of_three_stops_at_the_boundary
    (likes, like, use_like), (posts, post, use_post), (_, account, use_account) = one_each(:Like, :Post, :Account)
    gives = @app.flow(likes, :Give, use_like, use_post)
    writes = @app.flow(posts, :Write, use_post, use_account)

    assert_equal [[gives], { post => true }], [flows(@app.slice(like)), outside(@app.slice(like))]
    assert_equal [[gives, writes], { account => true, like => false }], [flows(@app.slice(post)), outside(@app.slice(post))]
    assert_equal [[writes], { post => false }], [flows(@app.slice(account)), outside(@app.slice(account))]
  end

  def test_a_flow_over_all_three_reaches_the_third
    (likes, like, use_like), (_, post, use_post), (_, account, use_account) = one_each(:Like, :Post, :Account)
    @app.flow(likes, :Give, use_like, use_post, use_account)

    assert_equal({ account => true, post => true }, outside(@app.slice(like)))
  end

  # Two aggregates may say the same sentence, so each rule stays under what declares it.
  def test_the_rules_are_those_of_what_is_inside
    ferry
    boards = @app.flow(@crossings, :BoardWithPass, [@use_rides, { rides: :passengers }], @board)
    rules = @app.slice(@pass).rules

    assert_equal [@pass, @issue, @use_rides, boards], rules.keys
    assert_equal @pass.invariants, rules[@pass]
    assert_equal boards.postconditions, rules[boards]
    refute_same rules[@pass].first, @app.slice(@sailing).rules[@sailing].first
  end

  def test_a_machine_is_a_rule_of_its_aggregate
    ferry
    made = @passes.const_get(:PassMade)
    changed = @passes.const_get(:PassChanged)
    @pass.machine(:status, refusal: :used_up) do
      on made, to: :valid
      on changed, from: :valid
    end

    assert_equal [*@pass.invariants, @pass.machine], @app.slice(@pass).rules[@pass]
  end

  def test_a_module_that_is_missing_is_refused_and_not_left_out
    ferry
    @app.flow(@crossings, :BoardWithPass, @use_rides, @board)

    assert_match(/part .*UseRides, of a module that wasn't given/, assert_misdeclared { Slice.of(@sailing, [@crossings]) }.message)
    assert_match(/Pass is in no module that was given/, assert_misdeclared { Slice.of(@pass, []) }.message)
    assert_equal Slice.of(@sailing, [@crossings, @passes]), Slice.of(@sailing, [@passes, @crossings])
  end

  # A constant stays once it is defined, so each order is loaded in a Ruby of its own.
  BODY = <<~RUBY
    module %<mod>s
      extend Pinky::BoundedContext
      %<exposes>s
      class %<kind>sUsed < Pinky::Event; end
      class %<kind>s < Pinky::Aggregate
        evolve { on %<kind>sUsed }
      end
      class %<use>s < Pinky::Operation
        changes %<kind>s
        emits %<kind>sUsed
        def decide(*) = raise
      end
    end
  RUBY

  def printed(order, parts)
    Dir.mktmpdir("pinky-slice") do |folder|
      File.write("#{folder}/passes.rb", format(BODY, mod: "Passes", kind: "Pass", use: "UseRides", exposes: "exposes :use_rides, to: :flows"))
      File.write("#{folder}/crossings.rb", format(BODY, mod: "Crossings", kind: "Sailing", use: "Board", exposes: ""))
      { "one" => "BoardOne", "two" => "BoardTwo" }.each do |file, name|
        File.write("#{folder}/#{file}.rb", "module Crossings\n  class #{name} < Pinky::Flow\n#{parts.map { |part| "    part #{part}\n" }.join}  end\nend\n")
      end
      script = "ARGV.each { |file| require file }\n" \
               "modules = ObjectSpace.each_object(Module).grep(Pinky::BoundedContext)\n" \
               "modules.each { |mod| mod.send(:_inside).map { |name| mod.const_get(name) }.select { |kind| kind < Pinky::Aggregate }.sort_by(&:name)" \
               ".each { |kind| puts Pinky::Internal::Slice.of(kind, modules).inspect } if mod == Crossings }"
      out, status = Open3.capture2e(RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "-rpinky", "-rpinky/internal/slice",
                                    "-e", script, *order.map { |file| "#{folder}/#{file}.rb" })
      assert status.success?, out
      out
    end
  end

  def test_the_order_in_which_files_are_loaded_does_not_show
    parts = %w[Passes::UseRides Board]
    first = printed(%w[passes crossings one two], parts)

    assert_match(/BoardOne.*BoardTwo/, first)
    assert_equal first, printed(%w[crossings passes two one], parts)
    refute_equal first, printed(%w[passes crossings one two], parts.reverse), "the order of a flow's parts does show"
  end

  # What the spec of a module writes for a part depends on every flow of the app: another module's spec may use it.
  def test_what_the_parts_of_every_flow_have_to_do_with_each_other
    hold_owed
    @app.flow(@sales, :HoldOwed, [@owed_now, { owed: :cents }], @hold)
    @app.flow(@payments, :HoldAndCheck, @hold, @check_hold)
    links = @app.slice(@order).links

    assert_equal [[:owed], []], links.fetch(@owed_now).to_h.values
    assert_equal [[:payment_id], [:cents]], links.fetch(@hold).to_h.values
    assert_equal [[], [:payment_id]], links.fetch(@check_hold).to_h.values
    refute links.key?(@last_number)
    assert_equal links, @app.slice(@payment).links
  end
end
