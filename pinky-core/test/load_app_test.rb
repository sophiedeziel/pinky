# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky"
require_relative "support/misdeclared"
require_relative "support/plain_ruby"

# The layout of RFC 0013. Constants stay once they are defined, so each app loads in a Ruby of its own.
class LoadAppTest < Minitest::Test
  LIB = File.expand_path("../lib", __dir__)

  def setup = @folder = Dir.mktmpdir("pinky-app")
  def teardown = FileUtils.remove_entry(@folder)

  def write(path, text)
    file = File.join(@folder, path)
    FileUtils.mkdir_p(File.dirname(file))
    File.write(file, text)
  end

  # A file that opens a module and holds `body`.
  def open_module(path, home, body) = write(path, "module #{home}\n#{body}end\n")

  def module_file(home, lines = "", path: "app/#{home.downcase}.rb")
    write(path, "module #{home}\n  extend Pinky::BoundedContext\n#{lines}end\n")
  end

  # Passes, with one file of each kind that it needs. Crossings uses it, and it uses Crossings.
  def ferry
    module_file "Passes", "  exposes :issue, :show_pass\n  exposes :use_rides, to: :flows\n"
    open_module "app/passes/events.rb", "Passes", <<~RUBY
      class PassIssued < Pinky::Event
        field :rides, Integer
      end

      class RidesUsed < Pinky::Event
        field :rides, Integer
      end
    RUBY
    open_module "app/passes/aggregates/pass.rb", "Passes", <<~RUBY
      class Pass < Pinky::Aggregate
        field :rides_left, Integer
        evolve do
          creates(PassIssued) { |event| new(rides_left: event.rides) }
          on(RidesUsed) { |pass, event| pass.with(rides_left: pass.rides_left - event.rides) }
        end
      end
    RUBY
    open_module "app/passes/operations/issue.rb", "Passes", <<~RUBY
      class Issue < Pinky::Operation
        creates Pass
        emits PassIssued
        input { field :rides, Integer, min: 1 }
        def decide(input) = [PassIssued.new(rides: input.rides)]
      end
    RUBY
    open_module "app/passes/operations/use_rides.rb", "Passes", <<~RUBY
      class UseRides < Pinky::Operation
        changes Pass
        emits RidesUsed
        input { field :rides, Integer, min: 1 }
        def decide(_pass, input) = [RidesUsed.new(rides: input.rides)]
      end
    RUBY
    open_module "app/passes/operations/show_pass.rb", "Passes", <<~RUBY
      class ShowPass < Pinky::Operation
        reads Pass
        answers :rides_left
      end
    RUBY
  end

  # Runs `code` after app.rb in a new Ruby, and returns what it printed. `before` runs before load_app. `bundler` starts it
  # through Bundler, which has to find the library by its gemspec.
  def run_app(code = "", before: "", bundler: false)
    write "app.rb", "require \"pinky\"\n#{before}\nPinky.load_app(__dir__)\n"
    code = "require './app'\n#{code}"
    out, err, status = if bundler then PlainRuby.through_bundler("ruby", "-e", code, chdir: @folder)
                       else Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I#{LIB}", "-e", code, chdir: @folder)
                       end
    assert_predicate status, :success?, err
    out
  end

  # The app doesn't load, and the message says where and what to do.
  def assert_refused(problem, next_step, flags: [], env: {})
    write "app.rb", "require \"pinky\"\nPinky.load_app(__dir__)\n"
    code = "begin; require './app'; rescue ArgumentError => e; puts e.message; exit 3; end"
    out, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, **env }, RbConfig.ruby, *flags, "-I#{LIB}", "-e", code, chdir: @folder)

    assert_equal 3, status.exitstatus, out + err
    assert_match(problem, out)
    assert_match(/\nNext: .+\.\n\z/, out)
    assert_match(next_step, out[/\nNext: .*/m])
    out
  end

  # pnk reads them, to know which modules pinky.yml may name (RFC 0012). A test's own Pinky module, which
  # needs no file under app/, isn't one of them.
  def test_the_modules_of_a_loaded_app_are_known_in_the_order_of_their_files
    ferry
    module_file "Crossings"
    write "test/elsewhere.rb", "module Elsewhere\n  extend Pinky::BoundedContext\nend\n"
    before = "require_relative \"test/elsewhere\"\np Pinky::Internal::Layout.modules"

    assert_equal "[]\n[Crossings, Passes]\n", run_app("p Pinky::Internal::Layout.modules", before:, bundler: true)
  end

  def test_a_flow_runs_across_modules_and_two_modules_use_each_other
    ferry
    # Passes uses an operation of Crossings, and Crossings one of Passes: no order of whole modules loads both.
    module_file "Crossings", "  exposes :board_with_pass, :show_sailing, :open_sailing\n  exposes :count_boarding, to: :flows\n"
    module_file "Passes", "  exposes :issue, :show_pass, :ride_free\n  exposes :use_rides, to: :flows\n"
    open_module "app/crossings/events.rb", "Crossings", <<~RUBY
      class SailingOpened < Pinky::Event
      end

      class Boarded < Pinky::Event
      end
    RUBY
    open_module "app/crossings/aggregates/sailing.rb", "Crossings", <<~RUBY
      class Sailing < Pinky::Aggregate
        field :aboard, Integer
        evolve do
          creates(SailingOpened) { |_| new(aboard: 0) }
          on(Boarded) { |sailing, _| sailing.with(aboard: sailing.aboard + 1) }
        end
      end
    RUBY
    { "open_sailing" => "creates Sailing\n  emits SailingOpened\n  def decide(_) = [SailingOpened.new]",
      "count_boarding" => "changes Sailing\n  emits Boarded\n  def decide(_, _) = [Boarded.new]",
      "show_sailing" => "reads Sailing\n  answers :aboard" }.each do |name, body|
      open_module "app/crossings/operations/#{name}.rb", "Crossings", "class #{name.split("_").map(&:capitalize).join} < Pinky::Operation\n  #{body}\nend\n"
    end
    open_module "app/crossings/flows/board_with_pass.rb", "Crossings", <<~RUBY
      class BoardWithPass < Pinky::Flow
        part Passes::UseRides
        part CountBoarding
      end
    RUBY
    open_module "app/passes/flows/ride_free.rb", "Passes", <<~RUBY
      class RideFree < Pinky::Flow
        part Crossings::CountBoarding
      end
    RUBY

    out = run_app(<<~'RUBY')
      pass = Passes.issue(rides: 3).value[:pass_id]
      sailing = Crossings.open_sailing.value[:sailing_id]
      Crossings.board_with_pass(pass_id: pass, rides: 2, sailing_id: sailing)
      Passes.ride_free(sailing_id: sailing)
      p Passes.show_pass(pass_id: pass).value[:rides_left], Crossings.show_sailing(sailing_id: sailing).value[:aboard]
    RUBY

    assert_equal "1\n2\n", out
  end

  def test_kinds_load_in_order_across_modules_and_paths_byte_by_byte
    write "app/limits.rb", "LOADED = [\"limits\"]\nmodule Limits\nend\n"
    %w[Beta Alpha].each do |home|
      module_file home, "  LOADED << \"module #{home}\"\n"
      %w[zeta goat go_on go1].each do |name|
        open_module "app/#{home.downcase}/operations/#{name}.rb", home,
                    "LOADED << \"#{home}/#{name}\"\nclass #{name.split("_").map(&:capitalize).join} < Pinky::Operation\nend\n"
      end
      open_module "app/#{home.downcase}/events.rb", home, "LOADED << \"events #{home}\"\nclass Done < Pinky::Event\nend\n"
    end
    %w[Beta Alpha].each { |home| open_module "app/#{home.downcase}/operations/a1.rb", home, "LOADED << \"#{home}/a1\"\nclass A1 < Pinky::Operation\nend\n" }

    expected = ["limits", "module Alpha", "module Beta", "events Alpha", "events Beta",
                *%w[Alpha Beta].flat_map { |home| %w[a1 go1 go_on goat zeta].map { |name| "#{home}/#{name}" } }]
    assert_equal expected, run_app("puts LOADED").split("\n")
  end

  def test_hidden_files_are_ignored
    ferry
    write "app/.DS_Store", "\0"
    write "app/passes/operations/.DS_Store", "\0"
    write "app/passes/operations/.#issue.rb", "raise 'an editor lock'"
    write "app/.hidden/anything.rb", "raise 'hidden'"

    run_app
  end

  def test_a_file_that_was_required_already_runs_once_and_is_checked
    ferry
    before = "require_relative \"app/passes\"\nrequire_relative \"app/passes/events\"\nrequire_relative \"app/passes/aggregates/pass\"\n" \
             "require_relative \"app/passes/operations/issue\""
    # Issue declares a guard, which a second run would declare twice.
    open_module "app/passes/operations/issue.rb", "Passes", <<~RUBY
      $runs = $runs.to_i + 1
      class Issue < Pinky::Operation
        creates Pass
        emits PassIssued
        input { field :rides, Integer }
        requires("a pass has rides", refusal: :empty) { |input| input.rides > 0 }
        def decide(input) = [PassIssued.new(rides: input.rides)]
      end
    RUBY

    assert_equal "1\n", run_app("p $runs", before:)
  end

  def test_a_class_that_a_helper_in_the_module_s_file_builds_counts_where_it_is_assigned
    ferry
    module_file "Passes", "  exposes :record_offline\n  def self.recording(how) = Class.new(Pinky::Operation) { define_singleton_method(:how) { how } }\n"
    open_module "app/passes/operations/record_offline.rb", "Passes", "RecordOffline = recording(:offline)\n"

    assert_equal ":offline\n", run_app("p Passes.const_get(:RecordOffline).how")
  end

  def test_a_class_that_the_module_s_file_sets_itself_is_refused
    ferry
    module_file "Passes", "  [:RecordOffline].each { |name| const_set(name, Class.new(Pinky::Operation)) }\n"

    assert_refused(%r{Passes::RecordOffline, an operation, is defined in app/passes\.rb\.}, "move it to app/passes/operations/record_offline.rb.")
  end

  PLACES = "events.rb, aggregates/, operations/, flows/, listings/"

  # #116: refused as it is loaded, not at its first call.
  def test_an_operation_without_emits_is_refused_as_the_app_loads
    ferry
    open_module "app/passes/operations/use_rides.rb", "Passes", <<~RUBY
      class UseRides < Pinky::Operation
        changes Pass
        def decide(_pass, _input) = []
      end
    RUBY
    assert_refused "Passes::UseRides names no event", "add emits, with every event decide may give"
  end

  def test_an_operation_without_decide_is_refused_as_the_app_loads
    ferry
    open_module "app/passes/operations/use_rides.rb", "Passes", <<~RUBY
      class UseRides < Pinky::Operation
        changes Pass
        emits RidesUsed
        def decid(_pass, _input) = []
      end
    RUBY
    assert_refused "Passes::UseRides has no decide, but defines decid at", "rename decid to decide"
  end

  def test_a_misspelled_keyword_in_a_module_s_file_is_refused_as_the_app_loads
    ferry
    module_file "Passes", "  expose :issue\n"
    assert_refused(%r{Passes has no keyword expose, at \S+/app/passes\.rb:3\. Did you mean exposes\?}, "write exposes")
  end

  def test_a_folder_that_is_no_kind
    ferry
    open_module "app/passes/operation/extend.rb", "Passes", ""
    assert_refused(%r{can't place app/passes/operation/extend\.rb}, "app/passes/: #{PLACES}.")
  end

  def test_a_folder_inside_a_kind_s_folder
    ferry
    open_module "app/passes/operations/admin/extend.rb", "Passes", ""
    assert_refused(%r{can't place app/passes/operations/admin/extend\.rb}, PLACES)
  end

  def test_a_folder_without_its_module_s_file
    ferry
    open_module "app/crossings/events.rb", "Crossings", ""
    assert_refused(%r{can't place app/crossings/events\.rb: there is no app/crossings\.rb}, "write the module's file, app/crossings.rb, or move this one")
  end

  def test_a_file_that_is_not_an_rb_file
    ferry
    # Not issue.RB, which is the same file as issue.rb on a disk that ignores case.
    ["app/passes/operations/issue.rb.orig", "app/passes/operations/void.RB"].each do |path|
      write path, ""
      assert_refused(/can't place #{Regexp.escape(path)}: it isn't an \.rb file/, "remove it, or move it out of app/.")
      File.delete(File.join(@folder, path))
    end
  end

  def test_an_operation_among_the_aggregates
    ferry
    File.rename("#{@folder}/app/passes/operations/show_pass.rb", "#{@folder}/app/passes/aggregates/show_pass.rb")
    assert_refused(%r{Passes::ShowPass, an operation, is defined in app/passes/aggregates/show_pass\.rb\.},
                   "move it to app/passes/operations/show_pass.rb.")
  end

  def test_a_class_in_a_file_of_another_name
    ferry
    File.rename("#{@folder}/app/passes/operations/issue.rb", "#{@folder}/app/passes/operations/isue.rb")
    assert_refused(%r{Passes::Issue, an operation, is defined in app/passes/operations/isue\.rb\.},
                   "move it to app/passes/operations/issue.rb.")
  end

  def test_an_event_outside_events_rb
    ferry
    open_module "app/passes/operations/void.rb", "Passes", "class Voided < Pinky::Event\nend\nclass Void < Pinky::Operation\nend\n"
    assert_refused(%r{Passes::Voided, an event, is defined in app/passes/operations/void\.rb}, "move it to app/passes/events.rb.")
  end

  def test_two_operations_in_one_file
    ferry
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\nend\nclass Refund < Pinky::Operation\nend\n"
    assert_refused(/Passes::Refund, an operation/, "move it to app/passes/operations/refund.rb.")
  end

  def test_a_class_in_the_module_s_file_itself
    ferry
    module_file "Passes", "  class Void < Pinky::Operation\n  end\n"
    assert_refused(%r{Passes::Void, an operation, is defined in app/passes\.rb\.}, "move it to app/passes/operations/void.rb.")
  end

  def test_a_class_of_one_module_in_the_folder_of_another
    ferry
    module_file "Crossings"
    open_module "app/crossings/operations/void.rb", "Passes", "class Void < Pinky::Operation\nend\n"
    assert_refused(%r{Passes::Void, an operation, is defined in app/crossings/operations/void\.rb},
                   "move it to app/passes/operations/void.rb.")
  end

  def test_a_file_that_names_what_is_not_loaded_yet
    ferry
    open_module "app/passes/aggregates/void.rb", "Passes", "class Void < Pinky::Operation\n  reads Pass\n  emits Issue\nend\n"
    out = assert_refused(%r{app/passes/aggregates/void\.rb names Passes::.*Issue, which isn't loaded yet\.},
                         "move the class in app/passes/aggregates/void.rb to the place for what it is: events.rb, aggregates/, operations/, flows/ or listings/. If it is there already, correct the name.")
    assert_includes out, "Loaded before it: each module's file, events."
  end

  def test_a_module_s_file_that_names_a_kind
    ferry
    module_file "Passes", "  puts Pass\n"
    out = assert_refused(%r{app/passes\.rb names Passes::Pass, which isn't loaded yet\.}, "take what needs it out of app/passes.rb")
    assert_includes out, "Loaded before it: nothing."
  end

  # app.rb gives its own folder already, as every app does, so that alone was no help.
  def test_a_folder_without_app_says_to_create_it
    ferry
    FileUtils.mv("#{@folder}/app", "#{@folder}/elsewhere")
    assert_refused(/has no app\/ folder\./, "Next: create app/ there, with a module in it, or give Pinky.load_app the folder that has it.")

    FileUtils.mv("#{@folder}/elsewhere", "#{@folder}/app")
    run_app
  end

  # The advice is followed, and the app then loads (tickoff, #291).
  def test_a_constant_of_the_module_s_file_that_names_a_class_becomes_a_method
    ferry
    exposes = "  exposes :issue, :show_pass\n"
    { "[Pass]" => "Pass", "[\n    PassIssued\n  ].freeze" => "PassIssued" }.each do |value, name|
      module_file "Passes", "#{exposes}  KINDS = #{value}\n"
      assert_refused(%r{app/passes\.rb names Passes::#{name}, which isn't loaded yet\.},
                     "Next: write KINDS as a method there: def self.kinds. A constant there can't name #{name}, which loads later. " \
                     "Every class of the module then calls Passes.kinds.\n", **SHIPPED_PRISM)
      module_file "Passes", "#{exposes}  def self.kinds = #{value}\n"
      assert_equal "1\n", run_app("p Passes.kinds.size")
    end
    # Nothing under app/ defines it, so a method wouldn't find it either.
    module_file "Passes", "#{exposes}  KINDS = [Nope]\n"
    assert_refused(/names Passes::Nope/, "take what needs it out of app/passes.rb", **SHIPPED_PRISM)
  end

  # Each `Next:` is followed, and the app then loads (#106).
  def test_a_shared_constant_left_in_one_class_s_file_goes_in_the_module_s_file
    ferry
    exposes = "  exposes :issue, :show_pass\n"
    void = "class Void < Pinky::Operation\n  creates Pass\n  emits PassIssued\n  input { field :rides, Integer, max: MOST }\n" \
           "  def decide(input) = [PassIssued.new(rides: input.rides)]\nend\n"
    zone = "class Zone < Pinky::Operation\n  reads Pass\nend\n"
    open_module "app/passes/operations/void.rb", "Passes", void
    # Beside the class, and inside it.
    ["MOST = 9\n#{zone}", zone.sub("\n", "\n  MOST = 9\n")].each do |holding|
      module_file "Passes", exposes
      open_module "app/passes/operations/zone.rb", "Passes", holding
      assert_refused(%r{app/passes/operations/void\.rb names Passes::Void::MOST, which isn't loaded yet\.},
                     "Next: move MOST from app/passes/operations/zone.rb to the module's file, app/passes.rb. Every class of the module then finds it as MOST.")

      module_file "Passes", "#{exposes}  MOST = 9\n"
      open_module "app/passes/operations/zone.rb", "Passes", zone
      run_app
    end
  end

  # The module's file loads first, so a constant there can't name Pass, and a method can (#216).
  def test_a_shared_constant_that_names_a_class_of_the_module_becomes_a_method
    ferry
    exposes = "  exposes :issue, :show_pass\n"
    void = "class Void < Pinky::Operation\n  MINE = MOST\n  reads Pass\nend\n"
    zone = "class Zone < Pinky::Operation\n  reads Pass\nend\n"
    { "[Pass].freeze" => "Pass, which loads", "[1].map { Pass }" => "Pass, which loads", "{ PassIssued => Pass }" => "PassIssued and Pass, which load" }.each do |value, names|
      module_file "Passes", exposes
      open_module "app/passes/operations/void.rb", "Passes", void
      open_module "app/passes/operations/zone.rb", "Passes", "MOST = #{value}\n#{zone}"
      assert_refused(/names Passes::Void::MOST, which isn't loaded yet/,
                     "Next: write MOST from app/passes/operations/zone.rb as a method in the module's file, app/passes.rb: def self.most. " \
                     "A constant there can't name #{names} later. Every class of the module then calls Passes.most.\n", **SHIPPED_PRISM)

      module_file "Passes", "#{exposes}  def self.most = #{value}\n"
      open_module "app/passes/operations/void.rb", "Passes", void.sub("MOST", "Passes.most")
      open_module "app/passes/operations/zone.rb", "Passes", zone
      assert_equal "1\n", run_app("p Passes.most.size")
    end
  end

  # Zone loads after Void, so not even the method finds it while Void loads.
  def test_a_shared_constant_that_names_a_class_not_loaded_yet_is_read_during_a_call
    ferry
    issue = "class Issue < Pinky::Operation\n  creates Pass\n  emits PassIssued\n  input { field :rides, Integer, min: 1 }\n"
    zone = "class Zone < Pinky::Operation\n  reads Pass\nend\n"
    open_module "app/passes/operations/issue.rb", "Passes", "#{issue}  MINE = MOST\n  def decide(input) = [PassIssued.new(rides: input.rides)]\nend\n"
    open_module "app/passes/operations/zone.rb", "Passes", "MOST = [Zone]\n#{zone}"
    assert_refused(/names Passes::Issue::MOST/, "calls Passes.most, but only in code that a call runs, such as decide, since Zone isn't loaded yet here either.\n")

    module_file "Passes", "  exposes :issue, :show_pass\n  def self.most = [Zone]\n"
    open_module "app/passes/operations/issue.rb", "Passes", "#{issue}  def decide(input) = [PassIssued.new(rides: Passes.most.size)]\nend\n"
    open_module "app/passes/operations/zone.rb", "Passes", zone
    assert_equal "1\n", run_app("p Passes.show_pass(pass_id: Passes.issue(rides: 5).value[:pass_id]).value[:rides_left]")
  end

  # A block that is kept looks Pass up when it is called (storefront, #291), ::Pass is outside the module, and neither Integer nor a text is a class of the module.
  def test_a_shared_constant_that_names_no_class_while_loading_still_moves
    ferry
    write "lib/pass.rb", "class Pass\nend\n"
    write "app/limits.rb", "require_relative \"../lib/pass\"\nmodule Limits\nend\n"
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  MINE = MOST\n  reads Pass\nend\n"
    ["-> { Pass }", "[Integer, \"Pass\"]", "[::Pass]", "lambda { Pass }", "proc { Pass }", "Proc.new { Pass }", "Hash.new { |h, k| h[k] = Pass }"].each do |value|
      module_file "Passes", "  exposes :issue, :show_pass\n"
      open_module "app/passes/operations/zone.rb", "Passes", "MOST = #{value}\nclass Zone < Pinky::Operation\n  reads Pass\nend\n"
      assert_refused(/names Passes::Void::MOST/, "Next: move MOST from app/passes/operations/zone.rb to the module's file")

      module_file "Passes", "  exposes :issue, :show_pass\n  MOST = #{value}\n"
      open_module "app/passes/operations/zone.rb", "Passes", "class Zone < Pinky::Operation\n  reads Pass\nend\n"
      run_app
    end
  end

  # What comes before :: may be no constant, and a constant may start with an accented letter (storefront, on #286).
  def test_a_shared_constant_whose_value_starts_with_no_class_of_the_module_still_moves
    ferry
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  MINE = MOST\n  reads Pass\nend\n"
    { "self::BASE * 2" => "BASE = 4", "shelf::PI" => "def self.shelf = Math", "ÉTÉ * 2" => "ÉTÉ = 4" }.each do |value, needed|
      open_module "app/passes/operations/zone.rb", "Passes", "class Zone < Pinky::Operation\n  #{needed}\n  MOST = #{value}\n  reads Pass\nend\n"
      assert_refused(/names Passes::Void::MOST/, "Next: move MOST from app/passes/operations/zone.rb to the module's file", **SHIPPED_PRISM)
    end
  end

  def test_a_shared_constant_that_names_a_class_with_an_accent_becomes_a_method
    ferry
    events = File.read(File.join(@folder, "app/passes/events.rb"))
    write "app/passes/events.rb", events.sub(/end\n\z/, "class Égaré < Pinky::Event\nend\nend\n")
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  MINE = MOST\n  reads Pass\nend\n"
    open_module "app/passes/operations/zone.rb", "Passes", "MOST = [Égaré]\nclass Zone < Pinky::Operation\n  reads Pass\nend\n"
    assert_refused(/names Passes::Void::MOST/, "def self.most. A constant there can't name Égaré, which loads later.", **SHIPPED_PRISM)
  end

  # A method of the value looks Pass up when it is called.
  def test_a_shared_data_whose_method_names_a_class_still_moves
    ferry
    exposes = "  exposes :issue, :show_pass\n"
    row = "Row = Data.define(:rides) do\n  def pass = Pass\nend\n"
    zone = "class Zone < Pinky::Operation\n  reads Pass\nend\n"
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  MINE = Row\n  reads Pass\nend\n"
    open_module "app/passes/operations/zone.rb", "Passes", "#{row}#{zone}"
    assert_refused(/names Passes::Void::Row/, "Next: move Row from app/passes/operations/zone.rb to the module's file")

    module_file "Passes", "#{exposes}#{row}"
    open_module "app/passes/operations/zone.rb", "Passes", zone
    assert_equal "Passes::Pass\n", run_app("p Passes.module_eval('Row.new(rides: 1).pass')")
  end

  # Void may have forgotten its own, and moving another's would give it that one without a word (#216).
  def test_a_constant_that_several_files_assign_is_for_the_reader_to_choose
    ferry
    holding = ->(name, line = "") { open_module "app/passes/operations/#{name.downcase}.rb", "Passes", "class #{name} < Pinky::Operation\n#{line}  reads Pass\nend\n" }
    holding.call("Void", "  MINE = MOST\n")
    holding.call("Yard", "  MOST = 280\n")
    holding.call("Zone", "  MOST = 9\n")
    assert_refused(/names Passes::Void::MOST/,
                   "Next: choose the MOST that app/passes/operations/void.rb needs, since app/passes/operations/yard.rb and app/passes/operations/zone.rb each assign one. " \
                   "For a value of its own, assign MOST in app/passes/operations/void.rb, above the line that reads it. " \
                   "To share one, move one to the module's file, app/passes.rb. Every class of the module then finds it as MOST.\n", **SHIPPED_PRISM)

    mine = "p Passes.module_eval('[Void::MINE, Yard::MOST]')"
    holding.call("Void", "  MOST = 5\n  MINE = MOST\n")
    assert_equal "[5, 280]\n", run_app(mine)

    holding.call("Void", "  MINE = MOST\n")
    holding.call("Zone")
    module_file "Passes", "  exposes :issue, :show_pass\n  MOST = 9\n"
    assert_equal "[9, 280]\n", run_app(mine)
  end

  def test_a_small_letter_name_is_a_shared_constant_only_when_it_is_data
    ferry
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  ROW = Row\n  reads Pass\nend\n"
    { "Row = Data.define(:rides)" => "move Row from app/passes/operations/zone.rb", "Row = Class.new(Pinky::Operation)" => "move the class in" }.each do |line, advice|
      open_module "app/passes/operations/zone.rb", "Passes", "#{line}\nclass Zone < Pinky::Operation\n  reads Pass\nend\n"
      assert_refused(/names Passes::Void::Row, which isn't loaded yet/, advice)
    end
  end

  # --disable-gems, so that the Prism which ships with Ruby reads the files, and not the newer one of this bundle.
  SHIPPED_PRISM = { flags: ["--disable-gems"], env: { "RUBYOPT" => nil, "RUBYLIB" => nil } }.freeze

  def test_a_constant_that_is_only_text_is_not_told_to_move
    ferry
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  MORE = MOST\n  reads Pass\nend\n"
    zone = "class Zone < Pinky::Operation\n  reads Pass\nend\n"
    moved = "Next: move MOST from app/passes/operations/zone.rb to the module's file"
    {
      "NOTE = <<~TEXT\n  MOST = 9 is what the old docs said\nTEXT\n#{zone}" => "Next: move the class in",
      "=begin\nMOST = 9\n=end\n#{zone}" => "Next: move the class in",
      "MOST = 9\nclass (\n" => "Next: move the class in",
      "MOST = 9\n#{zone}" => moved,
      "MOST, LEAST = 9, 1\n#{zone}" => moved,
      "MOST ||= 9\n#{zone}" => moved
    }.each do |holding, advice|
      open_module "app/passes/operations/zone.rb", "Passes", holding
      assert_refused(/names Passes::Void::MOST, which isn't loaded yet/, advice, **SHIPPED_PRISM)
    end
  end

  # `Order::MOST` asks Order for it, so moving a MOST that another class holds wouldn't help, for a class or a module.
  def test_a_qualified_name_read_from_another_file_moves_nothing
    ferry
    open_module "app/passes/operations/zone.rb", "Passes", "class Zone < Pinky::Operation\n  MOST = 9\n  reads Pass\nend\n"
    { "Pass::MOST" => "Passes::Pass::MOST", "Shelf::MOST" => "Passes::Shelf::MOST" }.each do |read, missing|
      module_file "Passes", "  exposes :issue, :show_pass\n  module Shelf\n  end\n"
      open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  MORE = #{read}\n  reads Pass\nend\n"
      assert_refused(/names #{missing}, which isn't loaded yet/, "Next: move the class in", **SHIPPED_PRISM)
    end
  end

  def test_a_nested_class_s_own_constant_is_not_shared
    ferry
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  MORE = MOST\n  reads Pass\nend\n"
    nested = "class Zone < Pinky::Operation\n  class Row\n    MOST = 9\n  end\n  reads Pass\nend\n"
    [["app/passes/operations/zone.rb", "module Passes\n#{nested}end\n"],
     ["app/passes/operations/zone.rb", "module Passes\n  module Shelf\n    MOST = 9\n  end\n  class Zone < Pinky::Operation\n    reads Pass\n  end\nend\n"],
     ["app/passes/operations/zone.rb", nested.sub("class Zone", "class Passes::Zone").sub("  reads Pass\n", "")]].each do |path, text|
      write path, text
      assert_refused(/names Passes::Void::MOST, which isn't loaded yet/, "Next: move the class in", **SHIPPED_PRISM)
    end
    write "app/passes/operations/zone.rb", "class Passes::Zone < Pinky::Operation\n  MOST = 9\nend\n"
    assert_refused(/names Passes::Void::MOST/, "Next: move MOST from app/passes/operations/zone.rb", **SHIPPED_PRISM)
  end

  # The file that sorts first only has it as text.
  def test_the_file_that_assigns_the_constant_is_named
    ferry
    open_module "app/passes/operations/void.rb", "Passes", "class Void < Pinky::Operation\n  MORE = MOST\n  reads Pass\nend\n"
    open_module "app/passes/operations/rename.rb", "Passes", "class Rename < Pinky::Operation\n  NOTE = <<~TEXT\n    MOST = 100\n  TEXT\n  reads Pass\nend\n"
    open_module "app/passes/operations/zone.rb", "Passes", "class Zone < Pinky::Operation\n  MOST = 9\n  reads Pass\nend\n"
    assert_refused(/names Passes::Void::MOST/, "Next: move MOST from app/passes/operations/zone.rb", **SHIPPED_PRISM)
  end

  def test_a_class_in_the_module_s_file_that_names_a_kind
    ferry
    issue = File.read(File.join(@folder, "app/passes/operations/issue.rb")).lines[1..-2].join
    FileUtils.rm(File.join(@folder, "app/passes/operations/issue.rb"))
    exposes = "  exposes :issue, :show_pass\n"
    module_file "Passes", "#{exposes}#{issue}"
    assert_refused(%r{app/passes\.rb names Passes::Issue::Pass, which isn't loaded yet\.},
                   "Next: move Passes::Issue, an operation, to app/passes/operations/issue.rb.")

    module_file "Passes", exposes
    open_module "app/passes/operations/issue.rb", "Passes", issue
    run_app
  end

  def test_a_class_written_with_its_module_s_name_in_front
    ferry
    write "app/passes/operations/void.rb", "class Passes::Void < Pinky::Operation\n  reads Pass\nend\n"
    assert_refused(%r{app/passes/operations/void\.rb names Passes::Void::Pass, which it doesn't find\.},
                   "open the module, then the class: module Passes")
  end

  # Ruby prints an error's cause after it, and a beginner reads the second one.
  def test_a_name_that_is_not_loaded_is_printed_once
    ferry
    open_module "app/passes/aggregates/void.rb", "Passes", "class Void < Pinky::Aggregate\n  field :id, Nope\nend\n"
    write "app.rb", "require \"pinky\"\nPinky.load_app(__dir__)\n"
    _, err, status = Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I#{LIB}", "app.rb", chdir: @folder)

    refute_predicate status, :success?
    assert_match(/^Next: move the class in app\/passes\/aggregates\/void\.rb/, err)
    refute_includes err, "NameError"
  end

  def test_a_file_that_does_not_define_what_its_name_says
    ferry
    write "app/passes/operations/void.rb", ""
    assert_refused(%r{app/passes/operations/void\.rb doesn't define Passes::Void\.}, "define it, or remove the file.")
  end

  def test_a_name_shown_that_no_file_defines
    ferry
    module_file "Passes", "  exposes :void\n"
    assert_refused(/Passes shows void, but has no Void/, "define class Void")
    module_file "Passes", "  exposes :void, to: :flows\n"
    assert_refused(/Passes shows void, but has no Void/, "correct the name.")
  end

  def test_nothing_of_a_module_is_left_to_autoload
    ferry
    write "lib/void.rb", "module Passes\n  class Void < Pinky::Operation\n  end\nend\n"
    # Exposed or not, and also a constant that is no class of a kind.
    ["exposes :void\n  autoload :Void", "autoload :Void", "autoload :Helper"].each do |lines|
      module_file "Passes", "  #{lines}, File.expand_path(\"../lib/void.rb\", __dir__)\n"
      assert_refused(/Passes::(Void|Helper) is left to autoload/, "remove the autoload")
    end
  end

  # Code that app.rb requires after load_app, as RFC 0013 allows.
  def run_after(code)
    write "lib/more.rb", code
    write "app.rb", "require \"pinky\"\nPinky.load_app(__dir__)\nrequire_relative \"lib/more\"\n"
    Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I#{LIB}", "app.rb", chdir: @folder)
  end

  def test_a_class_added_after_load_app_is_refused
    ferry
    # The module's file has no exposes line, so that the last file may write one.
    module_file "Passes"
    operation = "  class Void < Pinky::Operation\n  end\n"
    outside = "  ::Outside = Class.new(Pinky::Operation)\n  Void = ::Outside\n"
    [operation, "#{operation}  exposes :void\n", "  Void = Class.new(Pinky::Operation)\n", outside].each do |body|
      _, err, status = run_after("module Passes\n#{body}end\n")

      refute_predicate status, :success?, body
      assert_match(%r{lib/more\.rb adds Passes::Void, an operation, after the app was loaded}, err)
      assert_match(%r{^Next: move it to app/passes/operations/void\.rb\.$}, err)
    end
    _, err, = run_after("module Passes\n  autoload :Void, \"void\"\nend\n")
    assert_match(/Passes::Void is left to autoload/, err)
  end

  def test_code_required_after_load_app_may_call_the_modules
    ferry
    out, err, status = run_after(<<~RUBY)
      module Report
        Row = Data.define(:rides)
        def self.row = Row.new(rides: Passes.show_pass(pass_id: Passes.issue(rides: 2).value[:pass_id]).value[:rides_left])
      end
      module Passes
        MOST = 3
        Again = Issue
      end
      p Report.row.rides
    RUBY

    assert_predicate status, :success?, err
    assert_equal "2\n", out
  end

  SHIPPING = "module Shipping\n  extend Pinky::BoundedContext\nend\n"

  # Shared code goes in lib/ at first, and a module's rules would go there with it (#90).
  def test_a_module_outside_app_is_refused
    ferry
    write "lib/shipping.rb", SHIPPING
    ["app/passes.rb", "app/shipping.rb"].each do |path|
      # Required by the file of Passes, then by a file of its own that leaves the module to lib/.
      write path, "#{File.read("#{@folder}/#{path}") if path == "app/passes.rb"}require_relative \"../lib/shipping\"\n"
      assert_refused(%r{\Alib/shipping\.rb makes Shipping a Pinky module}, "write module Shipping in app/shipping.rb, with extend Pinky::BoundedContext, and put its classes in app/shipping/.")
    end
  end

  def test_a_module_inside_another_is_refused
    module_file "Passes", "  module Rides\n    extend Pinky::BoundedContext\n  end\n"
    assert_refused(%r{\Aapp/passes\.rb makes Passes::Rides a Pinky module, and Pinky modules can't be nested in another module yet\.},
                   "make it a module of its own: module Rides at the top level, in app/rides.rb, with its classes in app/rides/.")
  end

  def test_a_module_without_a_name_is_refused
    ferry
    _, err, status = run_after("Module.new { extend Pinky::BoundedContext }\n")

    refute_predicate status, :success?
    assert_match(%r{lib/more\.rb makes a module without a name a Pinky module.*^Next: write it as module Name, in app/<name>\.rb\.}m, err)
  end

  def test_the_file_named_is_the_one_that_extends_the_module
    ferry
    write "lib/shipping.rb", "module Shipping\nend\n"
    _, err, status = run_after("require_relative \"shipping\"\nShipping.extend(Pinky::BoundedContext)\n")

    refute_predicate status, :success?
    assert_match(%r{lib/more\.rb makes Shipping a Pinky module, and Shipping's file is app/shipping\.rb\.}, err)
  end

  def test_a_module_required_before_or_after_load_app_is_refused
    ferry
    message = %r{lib/more\.rb makes Shipping a Pinky module.*^Next: write module Shipping in app/shipping\.rb}m
    _, err, status = run_after(SHIPPING)
    refute_predicate status, :success?
    assert_match(message, err)

    write "app.rb", "require \"pinky\"\nrequire_relative \"lib/more\"\nPinky.load_app(__dir__)\n"
    _, err, status = Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I#{LIB}", "app.rb", chdir: @folder)
    refute_predicate status, :success?
    assert_match(message, err)
  end

  def test_code_outside_app_may_open_a_module_that_has_its_page
    ferry
    write "lib/again.rb", "module Passes\n  extend Pinky::BoundedContext\nend\n"

    run_app("load './lib/again.rb'", before: "require_relative \"lib/again\"")
  end

  # Such as one that brings the search to a state quickly.
  def test_a_test_may_make_a_module_of_its_own
    ferry
    write "test/early.rb", SHIPPING
    write "test/late.rb", "class LateTest\n  module Seeded\n    extend Pinky::BoundedContext\n  end\n  Module.new { extend Pinky::BoundedContext }\nend\n"

    run_app("require './test/late'", before: "require_relative \"test/early\"")
  end

  # The module is in lib/, though the line that extends it is in test/.
  def test_a_helper_under_test_does_not_exempt_a_module_defined_elsewhere
    ferry
    write "test/helper.rb", "module Helper\n  def self.pinky(mod) = mod.extend(Pinky::BoundedContext)\nend\n"
    ship = "require_relative \"../test/helper\"\nmodule Ship\n  Helper.pinky(self)\nend\n"
    _, err, status = run_after(ship)
    refute_predicate status, :success?
    assert_match(%r{lib/more\.rb makes Ship a Pinky module}, err)

    write "app/limits.rb", "require_relative \"../lib/more\"\nmodule Limits\nend\n"
    assert_refused(%r{\Alib/more\.rb makes Ship a Pinky module}, "app/ship.rb")
  end

  # Ruby gives the file of `ruby test/late.rb` as a relative path.
  def test_a_test_run_by_its_path_may_make_a_module_of_its_own
    ferry
    write "app.rb", "require \"pinky\"\nPinky.load_app(__dir__)\n"
    write "test/late.rb", "require_relative \"../app\"\n#{SHIPPING}"
    _, err, status = Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I#{LIB}", "test/late.rb", chdir: @folder)

    assert_predicate status, :success?, err
  end

  def test_a_class_evaluated_under_the_name_of_a_file_that_is_not_there
    ferry
    open_module "app/passes/flows/refund.rb", "Passes", <<~RUBY
      class Refund < Pinky::Flow
        part UseRides
      end
      module_eval "class Void < Pinky::Operation; end", File.expand_path("../operations/void.rb", __dir__)
    RUBY

    assert_refused(%r{Passes::Void, an operation, is defined in app/passes/operations/void\.rb, which Pinky didn't load},
                   "write app/passes/operations/void.rb")
  end

  def test_a_module_s_file_named_with_a_capital
    ferry
    module_file "Zeta", path: "app/Zeta.rb"
    assert_refused(%r{app/Zeta\.rb is a module's file}, "name the file zeta.rb.")
  end

  def test_a_name_error_in_a_file_that_another_requires_names_that_file
    ferry
    open_module "app/passes/aggregates/void.rb", "Passes", "require_relative \"../flows/refund\"\n"
    open_module "app/passes/flows/refund.rb", "Passes", "class Refund < Pinky::Flow\n  part Nope\nend\n"

    assert_refused(%r{\Aapp/passes/flows/refund\.rb names Passes::Refund::Nope}, "app/passes/flows/refund.rb")
  end

  # Ruby lists constants in an order that depends on its version and on which name it saw first (#238). Of modules whose
  # names have one file, the app gets the same one all the same.
  def test_of_modules_that_have_one_file_the_same_one_is_found
    names = %w[ABTest AB_Test AbTest Ab_Test]
    found = names.permutation.first(12).map do |order|
      write("app/ab_test.rb", order.map { |name| "module #{name}\n  extend Pinky::BoundedContext\nend\n" }.join)
      out, = Open3.capture2e(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-I", LIB, "-e", "require 'pinky'; Pinky.load_app(ARGV[0]); print Pinky::Internal::Layout.modules.first", @folder)
      out
    end

    assert_equal ["ABTest"], found.uniq
  end

  def test_limits_are_a_plain_module
    write "app/limits.rb", "module Limits\n  extend Pinky::BoundedContext\nend\n"
    assert_refused(/no module can be called Limits/, "make it a plain Ruby module")
    write "app/limits.rb", ""
    assert_refused(/doesn't define the module Limits/, "define it, or remove the file.")
    write "app/limits.rb", "module Limits\nend\n"
    open_module "app/limits/events.rb", "Limits", ""
    assert_refused(/no module can be called Limits/, "move the file")
  end

  # Ruby then gives the names in a folder in another encoding than the folder's path (#306).
  def test_a_file_with_an_accent_loads_and_is_named_under_the_locale_c
    @folder = File.join(@folder, "caf\u00e9").tap { |inside| Dir.mkdir(inside) }
    ferry
    env = { "LC_ALL" => "C" }
    open_module "app/passes/operations/r\u00e9gler.rb", "Passes", "class R\u00e9gler < Pinky::Operation\n  reads Pass\n  answers :rides_left\nend\n"
    write "app.rb", "require \"pinky\"\nPinky.load_app(__dir__)\n"
    out, status = Open3.capture2e(env, RbConfig.ruby, "-I#{LIB}", "-e", "require './app'", chdir: @folder)
    assert_predicate status, :success?, out

    write "app/passes/operations/\u00e9t\u00e9.rb", ""
    assert_refused(%r{\Aapp/passes/operations/\u00e9t\u00e9\.rb doesn't define }, /or remove the file/, env:)
  end

  # events.rb reads it, so the event isn't loaded yet and only its text says that it is one (storefront, #291).
  def test_a_shared_constant_that_names_an_event_not_loaded_yet_becomes_a_method
    ferry
    events = File.read(File.join(@folder, "app/passes/events.rb"))
    zone = "class Zone < Pinky::Operation\n  reads Pass\nend\n"
    write "app/passes/events.rb", events.sub("module Passes\n", "module Passes\n  MINE = MOST\n")
    open_module "app/passes/operations/zone.rb", "Passes", "MOST = [PassIssued]\n#{zone}"
    assert_refused(/names Passes::MOST/, "def self.most. A constant there can't name PassIssued, which loads later. Every class of the module then calls Passes.most, " \
                                         "but only in code that a call runs, such as decide, since PassIssued isn't loaded yet here either.\n", **SHIPPED_PRISM)

    write "app/passes/events.rb", events
    module_file "Passes", "  exposes :issue, :show_pass\n  def self.most = [PassIssued]\n"
    open_module "app/passes/operations/zone.rb", "Passes", zone
    assert_equal "1\n", run_app("p Passes.most.size")
  end

  def test_of_several_values_only_the_one_that_names_a_class_becomes_a_method
    ferry
    exposes = "  exposes :issue, :show_pass\n"
    zone = "class Zone < Pinky::Operation\n  reads Pass\nend\n"
    void = "class Void < Pinky::Operation\n  MINE = MOST\n  reads Pass\nend\n"
    open_module "app/passes/operations/yard.rb", "Passes", "class Yard < Pinky::Operation\n  MOST = [Pass]\n  reads Pass\nend\n"
    open_module "app/passes/operations/zone.rb", "Passes", "MOST = 9\n#{zone}"
    open_module "app/passes/operations/void.rb", "Passes", void
    shared = "ove one to the module's file, app/passes.rb. Every class of the module then finds it as MOST. " \
             "If that one names Pass, write it as a method there instead, def self.most, and call Passes.most.\n"
    assert_refused(/names Passes::Void::MOST/, "above the line that reads it. To share one, m#{shared}", **SHIPPED_PRISM)

    # Read by the module's own file, where a value of its own is the shared one.
    open_module "app/passes/operations/void.rb", "Passes", void.sub("  MINE = MOST\n", "")
    module_file "Passes", "#{exposes}  LEAST = MOST\n"
    assert_refused(/app\/passes\.rb names Passes::MOST/, "each assign one. Then m#{shared}", **SHIPPED_PRISM)

    open_module "app/passes/operations/zone.rb", "Passes", zone
    module_file "Passes", "#{exposes}  MOST = 9\n  LEAST = MOST\n"
    run_app
  end
end
