# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# Which other specs an export finds, and what keeps it from connecting to them.
class ExportBesideTest < Minitest::Test
  include Exported

  # Desk sells a pass and has a till. Shop sells one too, with a receipt that Desk knows nothing of.
  APP = <<~RUBY
    module Passes
      extend Pinky::BoundedContext
      exposes :sell_pass, to: :flows
      class PassSold < Pinky::Event; end
      class Pass < Pinky::Aggregate
        evolve { creates(PassSold) { |_event| new } }
        machine(:status, refusal: :gone, next: "Pick another one.") { on PassSold, to: :sold }
      end
      class SellPass < Pinky::Operation
        creates Pass
        emits PassSold
        def decide(_input) = [PassSold.new]
      end
    end
    module Desk
      extend Pinky::BoundedContext
      exposes :sell
      class TillOpened < Pinky::Event; end
      class Till < Pinky::Aggregate
        evolve { creates(TillOpened) { |_event| new } }
        machine(:status, refusal: :gone, next: "Pick another one.") { on TillOpened, to: :open }
      end
      class OpenTill < Pinky::Operation
        creates Till
        emits TillOpened
        def decide(_input) = [TillOpened.new]
      end
      class Sell < Pinky::Flow
        part OpenTill
        part Passes::SellPass
      end
    end
  RUBY
  SHOP = <<~RUBY
    module Shop
      extend Pinky::BoundedContext
      exposes :gift
      class ReceiptMade < Pinky::Event; end
      class Receipt < Pinky::Aggregate
        evolve { creates(ReceiptMade) { |_event| new } }
        machine(:status, refusal: :gone, next: "Pick another one.") { on ReceiptMade, to: :made }
      end
      class MakeReceipt < Pinky::Operation
        creates Receipt
        emits ReceiptMade
        def decide(_input) = [ReceiptMade.new]
      end
      class Gift < Pinky::Flow
        part MakeReceipt
        part Passes::SellPass
      end
    end
  RUBY

  def others(source, name)
    modules = app(source).uniq
    @apps.uniq!
    home, short = name.split("::")
    TLA::Export::Others.new(Pinky::Internal::Slice.of(Object.const_get(home).const_get(short, false), modules), modules)
  end

  def flows(others, there) = others.connected(there).flows.map { |one| [one.flow.name, one.own] }

  def test_which_flows_a_connected_spec_writes_itself
    desk = others(APP, "Desk::Till")

    assert_equal ["Passes"], desk.names
    assert_nil desk.obstacle(["Passes"])
    assert_empty others(APP, "Passes::Pass").names
    assert_equal [["Desk::Sell", true]], flows(desk, ["Passes"])
    # Desk has half of what Shop does to a pass, and doesn't use Shop.
    half = others(APP + SHOP, "Desk::Till")

    assert_nil half.obstacle(["Passes"])
    assert_equal [["Desk::Sell", true], ["Shop::Gift", false]], flows(half, ["Passes"])
  end

  # Passes sells two passes at once by itself. Its own spec has all of that flow, so Desk takes it from there and doesn't write it again.
  def test_a_flow_that_a_used_spec_has_whole_is_not_written_here
    pair = { "exposes :sell_pass, to: :flows" => "exposes :sell_pass, to: :flows\n  exposes :sell_pair", /^end\nmodule Desk$/ => "  class SellPair < Pinky::Flow\n    part SellPass\n  end\nend\nmodule Desk" }
    source = pair.reduce(APP) { |text, (right, wrong)| text.sub(right) { wrong }.tap { |changed| refute_equal text, changed, right.to_s } }

    assert_equal [["Desk::Sell", true]], flows(others(source, "Desk::Till"), ["Passes"])
    # With half of a Shop's flow beside it, only that half is written.
    assert_equal [["Desk::Sell", true], ["Shop::Gift", false]], flows(others(source + SHOP, "Desk::Till"), ["Passes"])
  end

  # Kiosk sells passes and has nothing else. Desk has all of its flow, and doesn't use Kiosk.
  def test_a_flow_of_a_module_that_the_spec_does_not_use
    kiosk = "module Kiosk\n  extend Pinky::BoundedContext\n  exposes :both\n  class Both < Pinky::Flow\n    part Passes::SellPass\n  end\nend\n"
    desk = others(APP + kiosk, "Desk::Till")

    assert_nil desk.obstacle(["Passes"])
    assert_equal [["Desk::Sell", true], ["Kiosk::Both", false]], flows(desk, ["Passes"])
  end

  # Desk also uses Crew, which is the only one with a spec. What Shop does to a pass is in Neighbours_change then.
  def test_a_flow_that_changes_only_what_has_no_spec
    crew = "module Crew\n  extend Pinky::BoundedContext\n  exposes :check_member, to: :flows\n  class Member < Pinky::Aggregate; field :name, String; end\n" \
           "  class CheckMember < Pinky::Operation\n    reads Member\n    answers :name\n  end\nend\n"
    source = crew + APP.sub("    part OpenTill\n", "    part OpenTill\n    part Crew::CheckMember\n") + SHOP

    assert_equal [["Desk::Sell", true]], flows(others(source, "Desk::Till"), ["Crew"])
    assert_equal [["Desk::Sell", true], ["Shop::Gift", false]], flows(others(source, "Desk::Till"), %w[Crew Passes])
  end

  # Passes is opened again after Desk, since each of the two has a flow with a part of the other. Neither spec uses the other one.
  def test_two_modules_that_use_each_other
    source = APP.sub("exposes :sell_pass, to: :flows", "\\0\n  exposes :swap").sub("exposes :sell\n", "\\0  exposes :open_till, to: :flows\n")
    source += "module Passes\n  class Swap < Pinky::Flow\n    part SellPass\n    part Desk::OpenTill\n  end\nend\n"

    assert_equal ["Passes"], others(source, "Desk::Till").partners
    assert_equal ["Desk"], others(source, "Passes::Pass").partners
    assert_nil others(source, "Desk::Till").obstacle(["Passes"])
    # Shop uses Passes, which isn't in a circle with it.
    assert_empty others(source + SHOP, "Shop::Receipt").partners
  end

  def test_a_flow_that_touches_nothing_of_its_own_module
    source = "#{APP}module Kiosk\n  extend Pinky::BoundedContext\n  exposes :both\n  class Coin < Pinky::Aggregate; end\n  class Both < Pinky::Flow\n    part Passes::SellPass\n  end\nend\n"

    assert_equal ["Kiosk::Both"], others(source, "Kiosk::Coin").nowhere.map(&:name)
    assert_empty others(source, "Desk::Till").nowhere
  end

  # The folder that is written to counts first, and what is wrong names the app's own files.
  def test_specs_are_found_in_both_folders
    write("spec/Passes.tla", "in spec")
    write("spec/Crew.tla", "crew")
    write("tmp/spec/Passes.tla", "in tmp")
    write("spec/Passes.cfg", "INIT Init")
    beside = TLA::Export::Beside.new(["tmp/spec", "spec"], app: @folder)

    assert_equal ["tmp/spec/Passes.tla", "spec/Crew.tla", nil], %w[Passes Crew Desk].map { |name| beside.file(name) }
    assert_equal({ "Passes" => "in tmp", "Crew" => "crew" }, beside.read(%w[Passes Crew]) { |path| File.read(path) })
    assert_equal({ "Crew" => "new" }, beside.read(["Crew"], { "Crew" => "new" }) { |path| File.read(path) })
    message = assert_no_answer(/can't read/) { beside.read(["Passes"]) { |path| raise TLA::NoAnswer.new("can't read #{path}:3", "correct #{path}.") } }

    assert_equal "can't read tmp/spec/Passes.tla:3\nNext: correct tmp/spec/Passes.tla.", message
    assert_no_answer(%r{There is no tmp/spec/Passes\.cfg}) { beside.values("Passes") }
    assert_empty TLA::Export::Beside.new(["spec"], app: @folder).values("Passes").others
    assert_nil TLA::Export::Beside.new(["not_there"], app: @folder).file("Passes")
  end
end
