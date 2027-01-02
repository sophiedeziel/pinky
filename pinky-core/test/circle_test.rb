# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky"
require_relative "support/misdeclared"
require_relative "support/plain_ruby"

# RFC 0036: two modules that use each other, directly or not, are refused. An app is loaded in a Ruby of its own, since
# constants stay once they are defined.
class CircleTest < Minitest::Test
  include Misdeclared

  LIB = File.expand_path("../lib", __dir__)

  # The ferry's desk and passes. Each module has one aggregate, and operations of each verb.
  DESK = { "OpenTill" => :creates, "CloseTill" => :changes, "CheckTill" => :reads }.freeze
  PASSES = { "SellPass" => :creates, "UseRide" => :changes, "CheckPass" => :reads }.freeze
  MALL = { "EndVisit" => :creates, "CheckVisit" => :reads }.freeze

  def setup = @folder = Dir.mktmpdir("pinky-circle")
  def teardown = FileUtils.remove_entry(@folder)

  def write(path, text)
    file = File.join(@folder, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, text)
  end

  def snake(name) = name.gsub(/(?<!^)([A-Z])/, "_\\1").downcase

  # A module with the aggregate `kind`, the operations of `operations`, and each flow with its parts in order. Every operation
  # and flow is exposed: each operation to flows too, unless it is named in `hidden`.
  def mod(name, kind, operations, flows: {}, hidden: [])
    calls = [*operations.keys.reject { |one| hidden.include?(one) }.map { |one| ":#{snake(one)}" }]
    write "app/#{snake(name)}.rb", <<~RUBY
      module #{name}
        extend Pinky::BoundedContext
        #{"exposes #{flows.keys.map { |one| ":#{snake(one)}" }.join(", ")}" if flows.any?}
        #{"exposes #{calls.join(", ")}, to: :flows" if calls.any?}
      end
    RUBY
    write "app/#{snake(name)}/events.rb", "module #{name}\n  class Made < Pinky::Event; end\n  class Changed < Pinky::Event; end\nend\n"
    write "app/#{snake(name)}/aggregates/#{snake(kind)}.rb", <<~RUBY
      module #{name}
        class #{kind} < Pinky::Aggregate
          field :count, Integer
          evolve do
            creates(Made) { |_| new(count: 0) }
            on(Changed) { |one, _| one.with(count: one.count + 1) }
          end
        end
      end
    RUBY
    operations.each do |operation, verb|
      body = { creates: "emits Made\n    def decide(_) = [Made.new]", changes: "emits Changed\n    def decide(_, _) = [Changed.new]", reads: "answers :count" }.fetch(verb)
      write "app/#{snake(name)}/operations/#{snake(operation)}.rb",
            "module #{name}\n  class #{operation} < Pinky::Operation\n    #{verb} #{kind}\n    #{body}\n  end\nend\n"
    end
    flows.each do |flow, parts|
      write "app/#{snake(name)}/flows/#{snake(flow)}.rb",
            "module #{name}\n  class #{flow} < Pinky::Flow\n#{parts.map { |part| "    part #{part}\n" }.join}  end\nend\n"
    end
  end

  # The ferry of RFC 0036's example: Passes::OpenDesk has a part of Desk, and Desk's flows have parts of Passes.
  def ferry(open_desk: "Passes")
    mod "Passes", "Pass", PASSES, flows: (open_desk == "Passes" ? { "OpenDesk" => ["UseRide", "Desk::OpenTill"] } : {})
    flows = { "Sell" => ["OpenTill", "Passes::SellPass"], "Ride" => ["CloseTill", "Passes::UseRide"] }
    flows["OpenDesk"] = ["Passes::UseRide", "OpenTill"] if open_desk == "Desk"
    mod "Desk", "Till", DESK, flows:
  end

  # What loading the app says: its error's message, or "loaded".
  def load_app(code = "")
    write "app.rb", "require \"pinky\"\nPinky.load_app(__dir__)\n"
    script = "begin; require './app'; #{code}; rescue ArgumentError => e; print e.message; exit 3; end; print 'loaded'"
    out, err, status = Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I#{LIB}", "-e", script, chdir: @folder)
    assert_includes [0, 3], status.exitstatus, out + err
    out
  end

  def test_two_modules_that_use_each_other_don_t_load
    ferry

    assert_equal <<~TEXT.chomp, load_app
      Desk and Passes use each other: a flow of each one has a part of another one. Pinky refuses that.
        Desk::Ride (app/desk/flows/ride.rb:4) has a part of Passes: Passes::UseRide.
        Desk::Sell (app/desk/flows/sell.rb:4) has a part of Passes: Passes::SellPass.
        Passes::OpenDesk (app/passes/flows/open_desk.rb:4) has a part of Desk: Desk::OpenTill.
      Next: move Passes::OpenDesk into Desk, so that Desk uses the others and none of them uses Desk. Then run this again.
    TEXT
  end

  def test_the_same_app_with_the_flow_moved_loads
    ferry(open_desk: "Desk")

    assert_equal "loaded", load_app("Desk.sell")
  end

  # RFC 0036, "What to do instead".
  def task_board(moved: false)
    accounts = moved ? {} : { "SignUp" => ["MakePerson", "Boards::MakeFirstBoard", "Lists::MakeToDoList"] }
    lists = moved ? {} : { "AddList" => ["Boards::UseBoard", "MakeList"] }
    boards = { "CreateBoard" => ["Accounts::UsePerson", "MakeBoard", "Lists::MakeToDoList"] }
    boards.merge!("SignUp" => ["Accounts::MakePerson", "MakeFirstBoard", "Lists::MakeToDoList"], "AddList" => ["UseBoard", "Lists::MakeList"]) if moved
    mod "Accounts", "Person", { "MakePerson" => :creates, "UsePerson" => :reads }, flows: accounts, hidden: moved ? [] : ["MakePerson"]
    mod "Boards", "Board", { "MakeFirstBoard" => :creates, "MakeBoard" => :creates, "UseBoard" => :reads }, flows: boards
    mod "Lists", "List", { "MakeToDoList" => :creates, "MakeList" => :creates }, flows: lists, hidden: moved ? [] : ["MakeList"]
  end

  def test_a_circle_of_three_names_every_flow_and_what_to_expose
    task_board

    assert_equal <<~TEXT.chomp, load_app
      Accounts, Boards and Lists use each other: a flow of each one has a part of another one. Pinky refuses that.
        Accounts::SignUp (app/accounts/flows/sign_up.rb:4) has parts of Boards and Lists: Boards::MakeFirstBoard and Lists::MakeToDoList.
        Boards::CreateBoard (app/boards/flows/create_board.rb:3) has parts of Accounts and Lists: Accounts::UsePerson and Lists::MakeToDoList.
        Lists::AddList (app/lists/flows/add_list.rb:3) has a part of Boards: Boards::UseBoard.
      Next: move Accounts::SignUp and Lists::AddList into Boards, so that Boards uses the others and none of them uses Boards. Expose Accounts::MakePerson and Lists::MakeList to flows. Then run this again.
    TEXT
  end

  def test_the_task_board_after_the_move_loads
    task_board(moved: true)

    assert_equal "loaded", load_app("Boards.sign_up")
  end

  def test_a_circle_that_no_module_can_take_says_so
    mod "Desk", "Till", DESK, flows: { "Sell" => ["OpenTill", "Passes::UseRide"] }
    mod "Passes", "Pass", PASSES, flows: { "Visit" => ["SellPass", "Mall::CheckVisit"] }
    mod "Mall", "Visit", MALL, flows: { "Leave" => ["EndVisit", "Desk::CloseTill"] }

    said = load_app
    assert_match(/\ADesk, Mall and Passes use each other: /, said)
    assert_includes said, "\nNext: no module of these has a part in every one of these flows, so moving them into one doesn't end it. " \
                          "Take a part of another module out of one flow, and give it only the record's id as input. " \
                          "Or put these flows into a new module, with an aggregate that each of them changes. Then run this again."
  end

  def test_a_read_part_closes_a_circle_too
    mod "Passes", "Pass", PASSES, flows: { "OpenDesk" => ["UseRide", "Desk::CheckTill"] }
    mod "Desk", "Till", DESK, flows: { "Sell" => ["OpenTill", "Passes::SellPass"] }

    assert_match(/\ADesk and Passes use each other: .*\n  Passes::OpenDesk \(app\/passes\/flows\/open_desk\.rb:4\) has a part of Desk: Desk::CheckTill\.\n/m, load_app)
  end

  def test_a_read_of_a_module_that_doesn_t_use_this_one_loads
    ferry(open_desk: "Desk")
    mod "Mall", "Visit", MALL, flows: { "Leave" => ["EndVisit", "Passes::CheckPass", "Desk::CheckTill"] }

    assert_equal "loaded", load_app
  end

  # Without load_app, as a test's own modules are, the circle is refused at the first use of one of its flows.
  def test_a_circle_without_load_app_raises_at_a_flow_s_first_use
    ruby = <<~RUBY
      module TestsDesk
        extend Pinky::BoundedContext
        exposes :sell
        exposes :open_till, to: :flows
        class Opened < Pinky::Event; end
        class Till < Pinky::Aggregate
          evolve { creates(Opened) { |_| new } }
        end
        class OpenTill < Pinky::Operation
          creates Till
          emits Opened
          def decide(_) = [Opened.new]
        end
      end
      module TestsPasses
        extend Pinky::BoundedContext
        exposes :sell_pass, to: :flows
        class Sold < Pinky::Event; end
        class Pass < Pinky::Aggregate
          evolve { creates(Sold) { |_| new } }
        end
        class SellPass < Pinky::Operation
          creates Pass
          emits Sold
          def decide(_) = [Sold.new]
        end
      end
      module TestsDesk
        class Sell < Pinky::Flow
          part OpenTill
          part TestsPasses::SellPass
        end
      end
    RUBY
    closing = "module TestsPasses\n  exposes :use_at_desk\n  class UseAtDesk < Pinky::Flow\n    part SellPass\n    part TestsDesk::OpenTill\n  end\nend\n"
    write "test/own.rb", ruby
    write "test/closing.rb", closing
    run = lambda do |extra|
      script = "require 'pinky'; require './test/own'; #{extra}; TestsDesk.sell; print 'ran'"
      out, err, = Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I#{LIB}", "-e", "begin; #{script}; rescue ArgumentError => e; print e.message; end", chdir: @folder)
      assert_empty err
      out
    end

    assert_equal "ran", run.call("")
    said = run.call("require './test/closing'")
    assert_match(/\ATestsDesk and TestsPasses use each other: .*\n  TestsPasses::UseAtDesk \(test\/closing\.rb:5\) has a part of TestsDesk: TestsDesk::OpenTill\.\nNext: /m, said)
  end

  # A part added after the app was loaded clears the flow's checked plan, so its next use checks it again.
  def test_a_part_added_after_loading_that_closes_a_circle_raises_at_the_next_use
    ferry(open_desk: "Desk")
    mod "Passes", "Pass", PASSES, flows: { "TopUp" => ["UseRide"] }
    add = ->(part) { load_app("Passes.top_up(pass_id: Desk.sell.value[:pass_id]); Passes.const_get(:TopUp).part(#{part}); Passes.top_up(pass_id: Desk.sell.value[:pass_id])") }

    assert_equal "loaded", add.call("Passes.const_get(:CheckPass)")
    assert_match(/\ADesk and Passes use each other: .*\n  Passes::TopUp \(-e:1\) has a part of Desk: Desk::OpenTill\.\n/m,
                 add.call("Desk.const_get(:OpenTill)"))
  end
end
