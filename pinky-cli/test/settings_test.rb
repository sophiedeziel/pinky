# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "psych"
require "rbconfig"
require "tmpdir"
require "pinky-cli"
require_relative "support/fake_bundle"

# RFC 0012's settings file, pinky.yml: the bounds an app sets for its search, and every mistake in it.
class SettingsTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  RUBY = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze
  CLI = Pinky::Internal::CLI
  Settings = CLI::Settings
  DEFAULTS = Pinky::Internal::Search::BOUNDS

  # RFC 0012's ferry company: the flow in Crossings uses Passes::UseRides. No flow links Depot or Harbour::Crossings.
  module Passes
    extend Pinky::BoundedContext
    exposes :use_rides, to: :flows

    class Pass < Pinky::Aggregate; end

    class RidesUsed < Pinky::Event; end

    class UseRides < Pinky::Operation
      changes Pass
      emits RidesUsed

      def decide(*) = []
    end
  end

  module Crossings
    extend Pinky::BoundedContext
    exposes :board_with_pass

    class BoardWithPass < Pinky::Flow
      part Passes::UseRides
    end
  end

  module Depot
    extend Pinky::BoundedContext
  end

  module Harbour
    module Crossings
      extend Pinky::BoundedContext
    end
  end

  MODULES = [Passes, Crossings, Depot, Harbour::Crossings].freeze
  NAMES = MODULES.map(&:name).freeze

  # The file with each module's short name written in full, so that the examples read as the RFC's.
  def settings(text, modules = MODULES)
    Settings.new(text.gsub(/^( {4})(\w[\w:]*):/) { "#{$1}SettingsTest::#{$2}:" }, modules)
  end

  def bounds(settings, mod) = settings.bounds(mod).then { |bounds| [bounds.steps, bounds.per_kind, bounds.states] }

  # Stops as a command does: with a failure that says the line, and one next step.
  def assert_refused(words, text)
    error = assert_raises(CLI::Failure) { settings(text) }

    assert_match(words, error.message)
    assert_match(/\nNext: .+\.\z/, error.message)
    assert_equal 1, error.message.scan("Next: ").size
    error.message
  end

  def test_an_app_without_the_file_gets_pinky_s_defaults
    Dir.mktmpdir do |folder|
      read = Settings.read(folder, MODULES)

      assert_equal([DEFAULTS], MODULES.map { |mod| read.bounds(mod) }.uniq)
      assert_equal [5, 2, 200_000], bounds(read, Crossings)
    end
  end

  def test_the_file_is_read_beside_app_rb
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "pinky.yml"), "search:\n  steps: 3\n")

      assert_equal [3, 2, 200_000], bounds(Settings.read(folder, MODULES), Crossings)
    end
  end

  # With YAML's other ending, its bounds would seem to be used (#278).
  def test_the_other_ending_of_yaml_is_refused
    Dir.mktmpdir do |folder|
      File.write(File.join(folder, "pinky.yaml"), "search:\n  steps: 3\n")
      assert_equal "Pinky reads pinky.yml, and not pinky.yaml.\nNext: rename it to pinky.yml.", assert_raises(CLI::Failure) { Settings.read(folder, MODULES) }.message

      File.write(File.join(folder, "pinky.yml"), "search:\n  steps: 4\n")
      assert_match(/\nNext: move what you need from pinky\.yaml to pinky\.yml, then remove it\.\z/, assert_raises(CLI::Failure) { Settings.read(folder, MODULES) }.message)

      File.delete(File.join(folder, "pinky.yaml"))
      assert_equal [4, 2, 200_000], bounds(Settings.read(folder, MODULES), Crossings)
    end
  end

  def test_every_line_is_optional
    ["", "# nothing yet\n", "search:\n", "search:\n  modules:\n", "search:\n  modules:\n    Crossings:\n", "---\n", "--- {}\n"].each do |text|
      assert_equal [5, 2, 200_000], bounds(settings(text), Crossings), text
    end
  end

  # The example of RFC 0012, "Setting them".
  def test_each_bound_is_looked_up_on_its_own_the_module_s_then_the_app_s_then_pinky_s
    read = settings(<<~YAML)
      search:
        states: 300_000 # every module

        modules:
          Crossings: # this module only
            steps: 6
            per_kind: 3
    YAML

    assert_equal [6, 3, 300_000], bounds(read, Crossings)
    assert_equal [5, 2, 300_000], bounds(read, Passes)
  end

  # The example of RFC 0012, "Choosing the bounds".
  def test_a_module_can_set_all_three_and_a_comment_says_why
    read = settings(<<~YAML)
      search:
        modules:
          Depot:
            per_kind: 3 # needs 3 orders: two fill the van, and the third overloads it
            states: 600_000 # with 3 per kind, the search stopped early at the default
    YAML

    assert_equal [5, 3, 600_000], bounds(read, Depot)
    assert_equal [5, 2, 200_000], bounds(read, Passes)
  end

  def test_a_module_goes_by_its_full_ruby_name
    read = settings("search:\n  modules:\n    Harbour::Crossings:\n      steps: 2\n")

    assert_equal [2, 2, 200_000], bounds(read, Harbour::Crossings)
    assert_equal [5, 2, 200_000], bounds(read, Crossings)
  end

  def test_the_values_tried_are_never_the_file_s
    read = settings("search:\n  steps: 1\n")

    assert_equal [DEFAULTS.integers, DEFAULTS.strings], [read.bounds(Depot).integers, read.bounds(Depot).strings]
  end

  # RFC 0017, "Setting it": looked up like the bounds, so a module can go back to the default.
  def test_values_is_looked_up_like_a_bound
    values = ->(text, mod) { settings(text).bounds(mod).values }
    app = "search:\n  values: field_limits\n  modules:\n    Depot:\n      values: field_limits_and_samples\n"
    single = "search:\n  modules:\n    Depot:\n      values: field_limits\n      steps: 8\n"

    assert_equal :field_limits_and_samples, values.call("", Depot)
    assert_equal %i[field_limits field_limits_and_samples], [values.call(app, Passes), values.call(app, Depot)]
    assert_equal %i[field_limits_and_samples field_limits], [values.call(single, Passes), values.call(single, Depot)]
    assert_equal [8, 2, 200_000], bounds(settings(single), Depot)
  end

  def test_values_is_one_of_two_words
    { "limits" => '"limits"', "6" => '"6"', '"field_limits"' => '"field_limits"', "" => "nothing", "[field_limits]" => "a list" }.each do |value, written|
      assert_refused(/\Apinky\.yml, line 2: values: is #{Regexp.escape(written)}, and it can only be field_limits_and_samples or field_limits\.\nNext: write /,
                     "search:\n  values: #{value}\n")
    end
    assert_refused(/line 4: values: is "all"/, "search:\n  modules:\n    Depot:\n      values: all\n")
  end

  # RFC 0017, "Linked modules that differ": the whole group once under each module's own bounds.
  def test_linked_modules_with_different_values_are_searched_twice
    searches = settings("search:\n  modules:\n    Crossings:\n      values: field_limits\n").searches

    assert_equal [[[Passes], [Passes, Crossings], :field_limits_and_samples], [[Crossings], [Passes, Crossings], :field_limits]],
                 searches.first(2).map { |search| [search.modules, search.together, search.bounds.values] }
  end

  def test_linked_modules_with_the_same_bounds_share_one_search
    searches = settings("search:\n  states: 300_000\n").searches

    assert_equal [[Passes, Crossings], [Depot], [Harbour::Crossings]], searches.map(&:modules)
    assert_equal [[Passes, Crossings], [Depot], [Harbour::Crossings]], searches.map(&:together)
    assert_equal [300_000], searches.map { |search| search.bounds.states }.uniq
  end

  # Crossings is searched together with Passes, under its own bounds, and Passes with Crossings under the app's.
  def test_a_module_with_bounds_of_its_own_is_searched_with_its_linked_modules_under_them
    searches = settings("search:\n  modules:\n    Crossings:\n      steps: 6\n").searches

    assert_equal [[[Passes], [Passes, Crossings], 5], [[Crossings], [Passes, Crossings], 6], [[Depot], [Depot], 5]],
                 searches.first(3).map { |search| [search.modules, search.together, search.bounds.steps] }
  end

  def test_an_unknown_key_is_refused_with_the_one_probably_meant
    assert_refused(/\Apinky\.yml, line 2: Pinky knows no key step: under search:\. Did you mean steps:\?/, "search:\n  step: 6\n")
    assert_refused(/line 1: Pinky knows no key searches: under the file\. Did you mean search:\?/, "searches:\n  steps: 6\n")
    assert_refused(/line 4: Pinky knows no key perkind: under SettingsTest::Crossings:\. Did you mean per_kind:\?/,
                   "search:\n  modules:\n    Crossings:\n      perkind: 3\n")
    assert_refused(/line 4: Pinky knows no key modules: under SettingsTest::Depot:/, "search:\n  modules:\n    Depot:\n      modules: 3\n")
    assert_refused(/line 2: Pinky knows no key time: under search:\.\nNext: write one of steps:, per_kind:, states:, inputs:, values:, modules:, or remove the line\./,
                   "search:\n  time: 60\n")
  end

  # Ruby's YAML keeps the last one and says nothing.
  def test_a_key_written_twice_is_refused
    assert_equal({ "search" => { "steps" => 3 } }, Psych.safe_load("search:\n  steps: 6\n  steps: 3\n"))

    assert_refused(/\Apinky\.yml, line 3: steps: is written twice under search:, also at line 2\.\nNext: keep one of them\./,
                   "search:\n  steps: 6\n  steps: 3\n")
    assert_refused(/line 3: search: is written twice under the file, also at line 1/, "search:\n  steps: 6\nsearch:\n  states: 3\n")
    assert_refused(/line 5: SettingsTest::Depot: is written twice under modules:, also at line 3/,
                   "search:\n  modules:\n    Depot:\n      steps: 6\n    Depot:\n      states: 9\n")
    assert_refused(/line 5: states: is written twice under SettingsTest::Depot:, also at line 4/,
                   "search:\n  modules:\n    Depot:\n      states: 6\n      states: 6\n")
    assert_refused(/line 4: modules: is written twice under search:, also at line 2/,
                   "search:\n  modules:\n    Depot:\n  modules:\n    Passes:\n")
  end

  def test_a_module_that_the_app_does_not_have_is_refused
    message = assert_refused(/\Apinky\.yml, line 3: the app has no module SettingsTest::Crosings\. Did you mean SettingsTest::Crossings\?/,
                             "search:\n  modules:\n    Crosings:\n      steps: 6\n")

    assert_includes message, "Next: write a module's full Ruby name: the app has #{NAMES.join(", ")}."
    error = assert_raises(CLI::Failure) { Settings.new("search:\n  modules:\n    Crossings:\n      steps: 6\n", MODULES) }
    assert_match(/the app has no module Crossings\./, error.message)
    error = assert_raises(CLI::Failure) { Settings.new("search:\n  modules:\n    Passes:\n", []) }
    assert_match(/the app has no module Passes\.\nNext: write a module's full Ruby name\.\z/, error.message)
  end

  def test_a_bound_is_a_whole_number_at_least_1
    { "0" => '"0"', "-1" => '"-1"', "2.5" => '"2.5"', "1e3" => '"1e3"', "many" => '"many"', "0x10" => '"0x10"', "010" => '"010"',
      '"6"' => '"6"', "'6'" => '"6"', "!!int 6" => '"6"', "+6" => '"\+6"', "1__0" => '"1__0"', "6_" => '"6_"', "6 7" => '"6 7"',
      "true" => '"true"', "~" => '"~"', "" => "nothing", "[6]" => "a list", "{ at: 6 }" => "keys of its own" }.each do |value, written|
      assert_refused(/\Apinky\.yml, line 2: steps: is #{written}, and a bound is a whole number, at least 1\.\nNext: write a number such as steps: 5\./,
                     "search:\n  steps: #{value}\n")
    end
    assert_refused(/line 4: states: is "none", and a bound is a whole number, at least 1\.\nNext: write a number such as states: 200000\./,
                   "search:\n  modules:\n    Depot:\n      states: none\n")
  end

  # RFC 0023, "Setting it": looked up as the other bounds are.
  def test_the_inputs_of_one_call_are_a_bound_too
    read = settings("search:\n  inputs: 20_000\n  modules:\n    Depot:\n      inputs: 5\n")

    assert_equal [10_000, 20_000, 5], [settings("").bounds(Depot), read.bounds(Crossings), read.bounds(Depot)].map(&:inputs)
    assert_refused(/line 2: inputs: is "0", and a bound is a whole number, at least 1\.\nNext: write a number such as inputs: 10000\./, "search:\n  inputs: 0\n")
  end

  def test_a_number_is_written_plainly_or_with_underscores
    assert_equal [1, 12, 300_000], bounds(settings("search:\n  steps: 1\n  per_kind: 12\n  states: 300_000\n"), Depot)
  end

  def test_what_is_not_keys_and_numbers_is_refused
    assert_refused(/line 1: the file holds a list, and no keys/, "- search\n")
    assert_refused(/line 1: the file holds "search", and no keys/, "search\n")
    assert_refused(/line 1: search: holds "6", and no keys/, "search: 6\n")
    assert_refused(/line 2: modules: holds a list, and no keys/, "search:\n  modules: [Depot]\n")
    assert_refused(/line 3: SettingsTest::Depot: holds "6", and no keys/, "search:\n  modules:\n    Depot: 6\n")
    assert_refused(/line 1: a key under the file isn't a plain name/, "\"search\":\n  steps: 6\n")
    assert_refused(/line 2: a key under search: isn't a plain name/, "search:\n  [steps]: 6\n")
    assert_refused(/line 1: search: uses an anchor or a tag/, "search: &all\n  steps: 6\n")
    assert_refused(/line 2: steps: is "6", and a bound/, "search:\n  steps: &six 6\n  states: *six\n")
    assert_refused(/line 3: SettingsTest::Depot: holds an alias, and no keys/, "search:\n  modules:\n    Depot: *all\n")
    assert_refused(/line 2: steps: is an alias, and a bound/, "search:\n  steps: *six\n")
    assert_refused(/\Apinky\.yml: it holds 2 documents\.\nNext: keep one/, "search:\n  steps: 6\n---\nsearch:\n  steps: 3\n")
  end

  def test_a_file_that_is_not_yaml_is_refused_with_its_line
    assert_refused(/\Apinky\.yml can't be read as YAML: .+, at line 2\.\nNext: correct that line/, "search:\n  steps: [6\n")
  end

  # Nothing in the file is run or built: a tag that names a Ruby class stays text.
  def test_the_file_is_only_data
    assert_refused(/line 2: steps: is "6", and a bound is a whole number/, "search:\n  steps: !ruby/object:Object 6\n")
    assert_refused(/line 1: search: uses an anchor or a tag/, "search: !ruby/object:Object\n  steps: 6\n")
  end

  # Until pnk check exists (#29), a command reaches the settings through App: a mistake is a Failure, which every command
  # turns into exit code 2.
  def test_a_command_reads_the_settings_of_the_loaded_app_and_a_mistake_is_exit_code_2
    Dir.mktmpdir do |folder|
      _, err, status = Open3.capture3(FakeBundle::ENVIRONMENT, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", "new", "ferry", chdir: folder)
      assert_predicate status, :success?, err
      script = <<~'RUBY'
        require "pinky-cli"
        cli = Pinky::Internal::CLI
        cli::Console.define_singleton_method(:run) do |_|
          cli::App.load
          cli::App.settings.searches.each { |search| puts "#{search.modules.join(" ")}: #{search.bounds.steps} #{search.bounds.states}" }
        end
        exit cli.run(["console"])
      RUBY
      run = -> { Open3.capture3(*RUBY, "-e", script, chdir: File.join(folder, "ferry")).then { |out, err, status| [out, err, status.exitstatus] } }

      assert_equal ["Passes: 5 200000\n", "", 0], run.call

      File.write(File.join(folder, "ferry/pinky.yml"), "search:\n  modules:\n    Passes:\n      steps: 6\n")
      assert_equal ["Passes: 6 200000\n", "", 0], run.call

      File.write(File.join(folder, "ferry/pinky.yml"), "search:\n  modules:\n    Pases:\n      steps: 6\n")
      out, err, code = run.call
      assert_equal ["", 2], [out, code]
      assert_equal "pinky.yml, line 3: the app has no module Pases. Did you mean Passes?\n" \
                   "Next: write a module's full Ruby name: the app has Passes.\n", err
    end
  end

  # Psych is slow to load. With settings it is loaded before the check listens for files, or it would count as the app's (#243).
  # Date is there either way (#363).
  def test_psych_is_loaded_only_for_a_file_with_something_in_it
    Dir.mktmpdir do |folder|
      Open3.capture3(FakeBundle::ENVIRONMENT, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", "new", "ferry", chdir: folder)
      script = 'require "pinky-cli"; at_exit { puts "psych: #{$LOADED_FEATURES.any? { |file| File.basename(file) == "psych.rb" }}, #{defined?(Date)}" }; exit Pinky::Internal::CLI.run(ARGV)'
      [[nil, false, "check"], ["", false, "check"], ["search:\n  steps: 3\n", true, "check"], ["search:\n  steps: 3\n", true, "explain"]].each do |text, loaded, command|
        File.write(File.join(folder, "ferry/pinky.yml"), text) if text
        out, err, status = Open3.capture3(*RUBY, "-e", script, command, chdir: File.join(folder, "ferry"))

        assert_equal [0, "psych: #{loaded}, constant"], [status.exitstatus, out.lines.last.chomp], [text, command, err].inspect
        refute_match(/it read/, out + err)
      end
    end
  end

  # Whatever else psych loads is loaded without it too, so that a check doesn't depend on whether there are settings. Psych
  # reads its encodings only once it parses.
  def test_an_app_without_settings_has_all_that_psych_loads_but_psych
    Dir.mktmpdir do |folder|
      Open3.capture3(FakeBundle::ENVIRONMENT, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", "new", "ferry", chdir: folder)
      script = <<~'RUBY'
        require "pinky-cli"
        Pinky::Internal::CLI::Check.load_app
        before = $LOADED_FEATURES.dup
        require "psych"
        Psych.parse_stream("")
        own, others = ($LOADED_FEATURES - before).partition { |file| file.include?("/psych/") || File.basename(file, ".*") == "psych" }
        puts own.any?, others
      RUBY

      assert_equal ["true\n", ""], Open3.capture3(*RUBY, "-e", script, chdir: File.join(folder, "ferry")).first(2)
    end
  end

  # storefront, on #367: the check read Ruby's file for the encoding while it ran, and had no answer.
  def test_an_app_without_settings_may_name_an_encoding_that_psych_loads
    Dir.mktmpdir do |folder|
      Open3.capture3(FakeBundle::ENVIRONMENT, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", "new", "ferry", chdir: folder)
      file = File.join(folder, "ferry/app/passes/operations/issue.rb")
      text = File.read(file)
      %w[UTF-16LE UTF-16BE].each do |name|
        File.write(file, text.sub("def decide(input) = ", "def decide(input) = Encoding.find(\"#{name}\") && "))
        out, err, status = Open3.capture3(*RUBY, "#{ROOT}/pinky-cli/exe/pnk", "check", chdir: File.join(folder, "ferry"))

        assert_includes File.read(file), name
        assert_equal 0, status.exitstatus, out + err
      end
    end
  end

  def test_pnk_new_does_not_create_the_file
    Dir.mktmpdir do |folder|
      Open3.capture3(FakeBundle::ENVIRONMENT, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", "new", "ferry", chdir: folder)

      assert_path_exists File.join(folder, "ferry/app.rb")
      refute_path_exists File.join(folder, "ferry/pinky.yml")
    end
  end

  # The second byte of \u00c9 is a control character in Latin-1, which YAML refuses (#321).
  def test_the_file_is_read_as_utf_8_whatever_the_locale
    Dir.mktmpdir do |folder|
      File.write("#{folder}/pinky.yml", "# \u00c9t\u00e9\nsearch:\n  steps: 3\n")
      code = "require 'pinky-cli'; print Pinky::Internal::CLI::Settings.read(ARGV[0], []).bounds(Kernel).steps"
      out, status = Open3.capture2e(*RUBY, "-E", "ISO-8859-1", "-e", code, folder)

      assert_equal ["3", true], [out, status.success?]
    end
  end
end
