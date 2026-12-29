# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

# An operation that isn't declared whole raises, when it is declared or at its first call.
class DeclarationTest < Minitest::Test
  include Misdeclared

  class LineAdded < Pinky::Event
    field :quantity, Integer
  end

  class LineChanged < Pinky::Event
    field :quantity, Integer
    field :note, String
  end

  class LineNoted < Pinky::Event
    field :note, Integer
  end

  class LineLost < Pinky::Event
  end

  class OrderLine < Pinky::Aggregate
    field :quantity, Integer

    evolve do
      creates(LineAdded) { |event| new(quantity: event.quantity) }
      on(LineChanged) { |line, event| line.with(quantity: event.quantity) }
      on LineNoted
    end
  end

  def refused(words, &)
    error = assert_misdeclared { Pinky::Internal.call(Class.new(Pinky::Operation, &), {}) }
    assert_match(words, error.message)
  end

  def test_an_operation_acts_on_one_aggregate
    refused(/what it acts on/) { nil }
    refused(/already/) { changes OrderLine; reads OrderLine }
    refused(/under Pinky::Aggregate/) { changes LineAdded }
  end

  def test_an_operation_names_events_its_aggregate_knows
    refused(/names no event/) { changes OrderLine; def decide(*) = [] }
    refused(/under Pinky::Event/) { changes OrderLine; emits OrderLine }
    refused(/two emits/) { changes OrderLine; emits LineChanged; emits LineNoted }
    refused(/no line for/) { changes OrderLine; emits LineLost; def decide(*) = [] }
    refused(/emits no event that does/) { creates OrderLine; emits LineChanged; def decide(*) = [] }
    refused(/creates one/) { changes OrderLine; emits LineAdded; def decide(*) = [] }
    refused(/no decide/) { changes OrderLine; emits LineChanged }
  end

  def test_decide_takes_the_state_and_the_input
    changing = /can't take \(order_line, input\)\.\nNext: write def decide\(order_line, input\)/
    refused(changing) { changes OrderLine; emits LineChanged; def decide(_line) = [] }
    refused(changing) { changes OrderLine; emits LineChanged; def decide(_line, _input, _more) = [] }
    refused(changing) { changes OrderLine; emits LineChanged; def decide(_line, input:) = [input] }
    refused(/can't take \(input\)/) { creates OrderLine; emits LineAdded; def decide = [] }
    refused(/can't take \(input\)/) { creates OrderLine; emits LineAdded; def decide(_line, _input) = [] }
  end

  def test_a_read_changes_nothing
    refused(/emits nothing/) { reads OrderLine; answers :quantity; emits LineChanged }
    refused(/decides nothing/) { reads OrderLine; answers :quantity; def decide(*) = [] }
    refused(/nothing differs/) { reads OrderLine; answers :quantity; ensures("same") { true } }
    refused(/answers nothing/) { reads OrderLine }
  end

  def test_an_answer_names_something_there_is
    refused(/not a field of .*OrderLine/) { reads OrderLine; answers :total }
    refused(/no method/) { reads OrderLine; answers total: Integer }
    refused(/type must be one of/) { reads OrderLine; answers total: Float }
    refused(/given once/) { reads OrderLine; answers :quantity, quantity: Integer }
    refused(/any event/) { changes OrderLine; emits LineChanged; answers :total; def decide(*) = [] }
    refused(/several types/) { changes OrderLine; emits LineChanged, LineNoted; answers :note; def decide(*) = [] }
    refused(/with a type/) { changes OrderLine; emits LineChanged; answers note: String; def decide(*) = [] }
  end

  def test_nobody_declares_the_id
    refused(/order_line_id/) { reads OrderLine; answers :quantity; input { field :order_line_id, Pinky::Id } }
  end

  def test_a_guard_is_a_sentence_a_code_and_a_block
    refused(/has no refusal:/) { requires("no code") { true } }
    refused(/needs a block/) { requires("no block", refusal: :no) }
    refused(/Pinky's own code/) { requires("taken", refusal: :not_found) { true } }
    refused(/twice/) { 2.times { requires("the same", refusal: :no) { true } } }
    refused(/twice/) { 2.times { ensures("the same") { true } } }
  end

  def test_a_block_does_not_ask_for_a_state_before_a_creation
    refused(/asks for more/) do
      creates OrderLine
      emits LineAdded
      ensures("grows") { |before, after, input| before && after && input }
      def decide(*) = []
    end
  end

  # The message says what the block of that operation is given (#278).
  def test_a_block_that_asks_for_too_much_is_told_what_it_is_given
    { creates: [LineAdded, "1 value ", "input", "2 values ", "after, input", ": an operation that creates has no state before"],
      changes: [LineNoted, "2 values ", "order_line, input", "3 values ", "before, after, input", ""] }.each do |verb, (event, few, guard, more, rule, why)|
      acts = proc { public_send(verb, OrderLine); emits event; define_method(:decide) { |*| [] } }
      refused(/gives #{few}to the block of "g", which asks for more\.\nNext: write \{ \|#{guard}\| … \}#{why}\.\z/) { class_eval(&acts); requires("g", refusal: :no) { |_a, _b, _c| true } }
      refused(/gives #{more}to the block of "e", which asks for more\.\nNext: write \{ \|#{rule}\| … \}#{why}\.\z/) { class_eval(&acts); ensures("e") { |_a, _b, _c, _d| true } }
    end
    refused(/gives 2 values .*\nNext: write \{ \|order_line, input\| … \}\.\z/) { reads OrderLine; answers :quantity; requires("g", refusal: :no) { |_a, _b, _c| true } }

    fits = Class.new(Pinky::Operation) do
      changes OrderLine
      emits LineNoted
      requires("g", refusal: :no) { |_line, _input| true }
      ensures("e") { |_before, _after, _input| true }
      def decide(_line, _input) = []
    end
    assert Pinky::Internal::Declaration.check(fits)
  end

  # An aggregate may be named like the input, or like one of Ruby's own words (storefront, on #295).
  def test_what_is_printed_for_a_block_or_decide_can_be_written
    ["Input", "OrderLine", "Itself", *Pinky::Internal::Names::RUBYS.map(&:capitalize)].each do |name|
      line = Class.new(Pinky::Aggregate) { field :quantity, Integer; evolve { creates(LineAdded) { |event| new(quantity: event.quantity) }; on LineNoted } }
      home = Module.new.tap { |mod| self.class.const_set("Named#{name}", mod) }
      home.const_set(name, line)
      edit = lambda do |guard, decide|
        Class.new(Pinky::Operation) { changes line; emits LineNoted; class_eval("requires('g', refusal: :no) #{guard}\n#{decide} = []") }
      end
      fits = "def decide(_line, _input)"
      message = ->(guard, decide) { assert_misdeclared { Pinky::Internal::Declaration.check(edit.call(guard, decide)) }.message }

      block = message.call("{ |_a, _b, _c| true }", fits)[/write (\{ \|.+\| … \})/, 1].sub("…", "true")
      decide = message.call("{ true }", "def decide(_input)")[/write (def decide\(.+?\))/, 1]
      assert Pinky::Internal::Declaration.check(edit.call(block, decide)), name
      assert_equal "{ |order_line, input| true }", block if name == "OrderLine"
      assert_equal "{ |state, input| true }", block if %w[Input Return End Class].include?(name)
    end
  end

  def test_an_operation_does_not_inherit_from_another
    parent = Class.new(Pinky::Operation)
    assert_misdeclared { Class.new(parent) }
  end

  def test_an_id_is_named_after_its_aggregate
    names = { "Passes::Pass" => :pass_id, "OrderLine" => :order_line_id, "APIKey" => :api_key_id, "Mp3" => :mp3_id }

    names.each { |name, id| assert_equal id, Pinky::Internal::Names.id_of(Struct.new(:name).new(name)) }
  end
end
