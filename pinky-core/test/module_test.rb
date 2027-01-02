# frozen_string_literal: true

require "minitest/autorun"
require "set"
require "pinky"
require_relative "support/misdeclared"

# Two modules of RFC 0008's ferry company, and what one can see of the other.
class ModuleTest < Minitest::Test
  include Misdeclared

  module Passes
    extend Pinky::BoundedContext
    exposes :issue, :give, :show_pass, :passes_left
    exposes :use_rides, to: :flows

    MOST_RIDES = 100

    class PassIssued < Pinky::Event
      field :rides, Integer
    end

    class RidesUsed < Pinky::Event
      field :rides, Integer
    end

    class Pass < Pinky::Aggregate
      field :rides_left, Integer

      evolve do
        creates(PassIssued) { |event| new(rides_left: event.rides) }
        on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
      end
    end

    class Issue < Pinky::Operation
      creates Pass
      emits PassIssued
      input { field :rides, Integer, min: 1, max: MOST_RIDES }

      def decide(input) = [PassIssued.new(rides: input.rides)]
    end

    class Give < Pinky::Operation
      creates Pass
      emits PassIssued

      def decide(_input) = [PassIssued.new(rides: 1)]
    end

    class UseRides < Pinky::Operation
      changes Pass
      emits RidesUsed
      input { field :rides, Integer, min: 1 }

      def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
    end

    class ShowPass < Pinky::Operation
      reads Pass
      answers :rides_left
    end

    class Void < Pinky::Operation
      reads Pass
      answers :rides_left
    end

    class PassesLeft < Pinky::Listing
      reads Pass
      answers :rides_left
    end
  end

  # What code of another module gets when it names something of Passes.
  module Crossings
    extend Pinky::BoundedContext

    def self.see(name) = eval("Passes::#{name}", binding, __FILE__, __LINE__)
  end

  # A module whose files are loaded when they are first needed.
  module Loading
    extend Pinky::BoundedContext
    autoload :Late, File.expand_path("support/autoloaded/late.rb", __dir__)

    def self.load_it = Late.new
  end

  def pinky_module(&) = Module.new { extend Pinky::BoundedContext }.tap { |mod| mod.module_eval(&) }

  def operation = Class.new(Pinky::Operation)

  def test_an_exposed_operation_is_called_by_its_name
    id = Passes.issue(rides: 10).value.fetch(:pass_id)

    assert_equal({ rides_left: 10 }, Passes.show_pass(pass_id: id).value)
  end

  def test_a_call_answers_as_the_operation_does
    assert_equal :invalid_input, Passes.issue(rides: 0).refusal.code
    assert_equal "rids is not known here. Did you mean rides?", Passes.issue(rids: 1).refusal.message
    assert_equal :invalid_input, Passes.issue(pinky: {}, rides: 1).refusal.code
  end

  def test_an_input_without_a_name_is_refused
    [Passes.issue(3), Passes.issue({ rides: 3 }), Passes.issue(3, rides: 3)].each do |answer|
      assert_equal :invalid_input, answer.refusal.code
      assert_equal "every input is given by name, such as rides: …", answer.refusal.message
    end
    assert_equal "every input is given by name, such as pass_id: …", Passes.show_pass(3).refusal.message
    assert_equal "this takes no input", Passes.give(3).refusal.message
  end

  def test_an_operation_exposed_to_flows_is_never_called_alone
    error = assert_raises(NoMethodError) { Passes.use_rides(rides: 1) }

    assert_match(/exposes use_rides to flows only.*^Next: call a flow that uses it, or write it in exposes without to:\./m, error.message)
    refute_respond_to Passes, :use_rides
  end

  def test_an_operation_that_is_not_shown_can_not_be_called
    error = assert_raises(NoMethodError) { Passes.void }

    assert_match(/undefined method/, error.message)
  end

  def test_nothing_else_crosses_the_boundary
    %w[Pass PassIssued RidesUsed Void MOST_RIDES].each do |name|
      error = assert_raises(NameError, name) { Crossings.see(name) }
      assert_match(/private constant/, error.message)
    end
  end

  def test_another_module_can_name_what_is_shown
    assert_equal %w[Give Issue PassesLeft ShowPass UseRides], Passes.constants(false).map(&:name).sort
    assert_operator Crossings.see("UseRides"), :<, Pinky::Operation
  end

  def test_what_a_module_shows_is_plain_data
    assert_equal [%i[issue give show_pass passes_left], [:use_rides]], [Passes.exposes, Passes.exposes(to: :flows)]
    assert_equal [[], []], [Crossings.exposes, Crossings.exposes(to: :flows)]
  end

  def test_a_constant_loaded_later_is_private_too
    2.times { assert_raises(NameError) { Loading::Late } }
    assert_kind_of Pinky::Event, Loading.load_it
    assert_raises(NameError) { Loading::Late }
  end

  def test_the_lines_may_come_after_the_classes
    shown = operation
    mod = Module.new do
      const_set(:EarlyConstant, 1)
      extend Pinky::BoundedContext
      const_set(:Board, shown)
      const_set(:Hidden, 1)
      exposes :board
    end

    assert_equal [:Board], mod.constants(false)
  end

  def test_a_name_with_capitals_together_is_found
    shown = operation
    mod = pinky_module { exposes :show_api_key; const_set(:ShowAPIKey, shown) }

    assert_equal [:ShowAPIKey], mod.constants(false)
  end

  def test_an_exposed_listing_is_called_by_its_name
    Pinky.from_empty do
      ids = [Passes.issue(rides: 3), Passes.issue(rides: 5)].map { |answer| answer.value.fetch(:pass_id) }

      assert_equal ids.zip([3, 5]).to_set { |id, rides| { pass_id: id, rides_left: rides } }, Passes.passes_left.value.to_set
    end
  end

  def test_offers_says_what_to_write_instead
    error = assert_raises(ArgumentError) { pinky_module { offers :use_rides, :top_up } }

    assert_match(/has no keyword offers, at #{Regexp.escape(__FILE__)}:#{__LINE__ - 2}: it is now exposes …, to: :flows\.\n/, error.message)
    assert error.message.end_with?("\nNext: write exposes :use_rides, :top_up, to: :flows."), error.message
    assert error.backtrace.first.start_with?("#{__FILE__}:"), error.backtrace.first
  end

  # RFC 0037: the old name raises, and says what to write.
  def test_the_old_name_says_what_to_write_instead
    error = assert_raises(NameError) { Module.new { extend Pinky::Module } }

    assert_equal "Pinky::Module is now Pinky::BoundedContext.\nNext: write extend Pinky::BoundedContext.", error.message
    assert error.backtrace.first.start_with?("#{__FILE__}:#{__LINE__ - 3}:"), error.backtrace.first
  end

  def test_the_new_name_makes_a_module
    mod = Module.new { extend Pinky::BoundedContext }

    assert_kind_of Pinky::BoundedContext, mod
  end

  def test_another_missing_name_gets_rubys_own_error
    error = assert_raises(NameError) { Pinky.const_get(:Modul) }

    assert_equal "uninitialized constant Pinky::Modul", error.message
  end

  # The trap RFC 0037 takes away: inside module Pinky, a bare Module is Ruby's.
  def test_a_bare_module_inside_pinky_is_rubys
    assert_same ::Module, Pinky.module_eval("Module", __FILE__, __LINE__)
  end

  def test_to_takes_only_flows
    error = assert_misdeclared { pinky_module { exposes :board, to: :everyone } }

    assert_match(/exposes to: :everyone, and to: takes only :flows\.\nNext: write to: :flows/, error.message)
  end

  def test_a_listing_is_never_exposed_to_flows
    listing = Class.new(Pinky::Listing)
    error = assert_misdeclared { pinky_module { const_set(:PassesLeft, listing); exposes :passes_left, to: :flows } }
    assert_match(/exposes .*PassesLeft to flows, and it is a listing\.\nNext: write it in exposes without to:/, error.message)

    assert_misdeclared { pinky_module { exposes :passes_left, to: :flows; const_set(:PassesLeft, listing) } }
  end

  def test_only_an_operation_a_flow_or_a_listing_is_shown
    error = assert_misdeclared { pinky_module { exposes :sailing; const_set(:Sailing, Class.new(Pinky::Aggregate)) } }
    assert_match(/Sailing is not an operation, a flow or a listing/, error.message)
  end

  def test_a_missing_operation_is_named_when_it_is_called
    mod = pinky_module { exposes :board_with_pass }

    assert_match(/has no BoardWithPass/, assert_misdeclared { mod.board_with_pass }.message)
  end

  def test_what_is_shown_is_named_once_and_as_a_call
    assert_misdeclared { pinky_module { exposes :board, :board } }
    assert_misdeclared { pinky_module { exposes :board; exposes :depart } }
    assert_misdeclared { pinky_module { exposes :board, to: :flows; exposes :depart, to: :flows } }
    assert_misdeclared { pinky_module { exposes :board; exposes :board, to: :flows } }
    [:Board, "board", :board?, :"board now"].each { |name| assert_misdeclared { pinky_module { exposes name } } }
  end

  def test_a_call_does_not_hide_a_method_of_every_module
    %i[name hash freeze exposes].each { |name| assert_misdeclared { pinky_module { exposes name } } }
  end

  # A module that exposes `name`, whose class answers 7 more than it is given.
  def exposing(name, flows: false)
    home = Module.new.tap { |mod| self.class.const_set("Exposing#{mod.object_id}", mod) }
    home.module_eval(<<~RUBY, "app.rb", 1)
      extend Pinky::BoundedContext
      exposes :#{name}
      #{"exposes :other, to: :flows" if flows}
      def self.helper = 1
      def helper = 1
      class Made < Pinky::Event; field :n, Integer; end
      class Till < Pinky::Aggregate; field :n, Integer; evolve { creates(Made) { |event| new(n: event.n) } }; end
      class #{name.to_s.split("_").map(&:capitalize).join} < Pinky::Operation
        creates Till
        emits Made
        input { field :n, Integer }
        answers :n
        def decide(input) = [Made.new(n: input.n + 7)]
      end
      class Other < Pinky::Operation; reads Till; answers :n; end
    RUBY
    home
  end

  # Pinky's own private methods, taken from the module itself so that a new one is tried too, and those of Ruby that they use
  # or that Ruby calls for a line of the app.
  OWN = Pinky::BoundedContext.private_instance_methods.sort.freeze
  RUBYS = %i[raise caller caller_locations method_added singleton_method_added].freeze

  # An app's call is a method of the module, so it would replace one of Pinky's of the same name (#287).
  def test_a_call_may_have_the_name_of_a_private_method_of_pinky
    names = [*OWN, *RUBYS].map { |name| name.name.delete_prefix("_").to_sym }.grep(/\A[a-z][a-z\d_]*\z/)
    assert_empty %i[show operation inside method_missing const_added refuse_inputs] - names

    names.product([false, true]).each do |name, flows|
      home = exposing(name, flows:)
      assert_equal 7 + 1, home.public_send(name, n: 1).value.fetch(:n), name
      assert_equal :invalid_input, home.public_send(name).refusal.code, name
      assert_equal [:n], home.inputs(name).keys, name
      assert_match(/exposes no call nope\./, assert_raises(ArgumentError) { home.inputs(:nope) }.message, name)
      assert_raises(NoMethodError) { home.nope }
      assert_match(/exposes other to flows only/, assert_raises(NoMethodError) { home.other }.message, name) if flows

      home.const_set(:Later, 1)
      assert_raises(NameError) { home::Later }
      typo = assert_raises(ArgumentError) { eval("module #{home}\n  expose :add\nend", TOPLEVEL_BINDING, "app.rb", 1) }
      assert_match(/has no keyword expose, at app\.rb:2\. Did you mean exposes\?/, typo.message, name)
    end
  end

  # No call starts with `_`, so an app can't replace such a method. The others here are safe for a reason of their own: Ruby
  # calls the first two, no call ends with `?`, and nothing in Pinky calls `offers`.
  def test_a_private_method_of_pinky_has_a_name_that_no_call_can_have
    assert_equal %i[const_added method_missing offers pinky_declaring?], OWN.reject { |name| name.start_with?("_") }
    assert_misdeclared { Module.new { extend Pinky::BoundedContext; exposes :_show } }
  end

  def test_only_a_ruby_module_becomes_one
    assert_misdeclared { Class.new { extend Pinky::BoundedContext } }
    assert_misdeclared { Module.new { include Pinky::BoundedContext } }
  end
end
