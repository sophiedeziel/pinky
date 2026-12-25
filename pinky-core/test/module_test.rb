# frozen_string_literal: true

require "minitest/autorun"
require "set"
require "pinky"
require_relative "support/misdeclared"

# Two modules of RFC 0008's ferry company, and what one can see of the other.
class ModuleTest < Minitest::Test
  include Misdeclared

  module Passes
    extend Pinky::Module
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
    extend Pinky::Module

    def self.see(name) = eval("Passes::#{name}", binding, __FILE__, __LINE__)
  end

  # A module whose files are loaded when they are first needed.
  module Loading
    extend Pinky::Module
    autoload :Late, File.expand_path("support/autoloaded/late.rb", __dir__)

    def self.load_it = Late.new
  end

  def pinky_module(&) = Module.new { extend Pinky::Module }.tap { |mod| mod.module_eval(&) }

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
      extend Pinky::Module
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

  def test_only_a_ruby_module_becomes_one
    assert_misdeclared { Class.new { extend Pinky::Module } }
    assert_misdeclared { Module.new { include Pinky::Module } }
  end
end
