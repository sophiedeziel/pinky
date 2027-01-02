# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky"
require_relative "../../pinky-core/test/support/plain_ruby"
require_relative "support/fake_bundle"

# Runs pnk as a person does, in a folder of its own.
class PnkTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  RUBY = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze

  def setup = @folder = Dir.mktmpdir("pnk")
  def teardown = FileUtils.remove_entry(@folder)

  def pnk(*arguments, inside: ".", typed: "", env: {})
    # HOME, so that the settings of whoever runs the tests don't reach irb.
    Open3.capture3({ **PlainRuby::ENVIRONMENT, **FakeBundle::ENVIRONMENT, "HOME" => @folder, **env }, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", *arguments, chdir: File.join(@folder, inside), stdin_data: typed)
         .then { |out, err, status| [out, err, status.exitstatus] }
  end

  def write(file, text) = File.write(File.join(@folder, file), text)
  def read(file) = File.read(File.join(@folder, file))

  # There is no answer: exit code 2, nothing on standard output, and one last line that says what to do.
  def assert_no_answer(words, *arguments, **)
    out, err, code = pnk(*arguments, **)

    assert_equal [2, ""], [code, out]
    assert_match(words, err)
    assert_match(/\nNext: .+\.\n\z/, err)
    assert_equal 1, err.scan("Next: ").size
    err
  end

  # Through Bundler: the gemspec has to give pnk, and what it needs. The install still takes the new app's Gemfile.
  def test_a_new_app_passes_its_tests
    out, err, status = PlainRuby.through_bundler("pnk", "new", "ferry", env: FakeBundle::ENVIRONMENT, chdir: @folder)
    app = File.join(File.realpath(@folder), "ferry")
    assert_equal [0, ""], [status.exitstatus, err]
    assert_equal <<~TEXT, out
      Created ferry, with one module: ferry/app/passes.rb.
      Installing its gems, with bundle install.
      fake bundle install --quiet in #{app}, with BUNDLE_GEMFILE=#{app}/Gemfile RUBYOPT=
      Installed the gems of ferry.
      Next: cd ferry, then bundle exec rake test.
    TEXT

    out, _, status = PlainRuby.through_bundler("ruby", "test/passes_test.rb", chdir: File.join(@folder, "ferry"))
    assert_predicate status, :success?, out
    assert_match(/2 runs, 4 assertions, 0 failures, 0 errors/, out)
  end

  def test_a_new_app_has_the_block_of_rfc_0005
    pnk("new", "ferry")
    version = Gem::Version.new(Pinky::VERSION).prerelease? ? 'branch: "main"' : "tag: \"v#{Pinky::VERSION}\""

    assert_includes read("ferry/Gemfile"), <<~RUBY
      git "https://github.com/sophiedeziel/pinky.git", #{version} do
        gem "pinky-core"
        gem "pinky-cli", group: :development, require: false
      end
    RUBY
  end

  # Exit code 2, as for any command that couldn't do all it was asked: a script that goes on would run the tests without gems.
  def test_a_failed_install_leaves_the_app_and_says_how_to_go_on
    env = { "FAKE_BUNDLE_EXIT" => "7", "FAKE_BUNDLE_SAYS" => "Could not reach rubygems.org." }
    out, err, code = pnk("new", "ferry", env:)

    assert_equal 2, code
    assert_match(/\ACreated ferry.*\nInstalling its gems, with bundle install\.\nfake bundle install --quiet in /, out)
    assert_equal <<~TEXT, err
      Could not reach rubygems.org.
      bundle install ended with exit code 7, so ferry has no gems yet. The app is there.
      Next: correct what bundle install said, then cd ferry, then bundle install, then bundle exec rake test.
    TEXT
    assert_path_exists File.join(@folder, "ferry/app/passes.rb")
  end

  def test_without_bundler_the_app_stays_and_next_says_how_to_install_it
    _, err, code = pnk("new", "ferry", env: { "PATH" => @folder })

    assert_equal 2, code
    assert_match(/\Abundle install can't start: No such file or directory - bundle\. ferry has no gems yet\. The app is there\.\n/, err)
    assert_match(/\nNext: install Bundler with gem install bundler, then cd ferry, then bundle install, then bundle exec rake test\.\n\z/, err)
    assert_path_exists File.join(@folder, "ferry/app/passes.rb")
  end

  def test_new_never_writes_over_what_is_there
    Dir.mkdir(File.join(@folder, "ferry"))
    write("ferry/app.rb", "mine")

    assert_no_answer(/ferry exists already/, "new", "ferry")
    assert_equal ["app.rb"], Dir.children(File.join(@folder, "ferry"))
    assert_equal "mine", read("ferry/app.rb")
  end

  def test_new_takes_one_name_that_can_be_a_folder
    assert_no_answer(/takes one name/, "new")
    assert_no_answer(/takes one name/, "new", "ferry", "boat")
    ["../ferry", "a/b", "-f", "1st", "", "two words", "a\nb"].each { |name| assert_no_answer(/can't name an app/, "new", name) }
    assert_empty Dir.children(@folder)
  end

  def test_console_has_the_app_loaded
    pnk("new", "ferry")
    out, _, code = pnk("console", inside: "ferry", typed: <<~'RUBY')
      id = Passes.issue(rides: 3).value[:pass_id]
      puts "left: #{Passes.show_pass(pass_id: id).value[:rides_left]}"
      puts Passes.use_rides(pass_id: id, rides: 9).refusal.next
    RUBY

    assert_equal 0, code
    assert_match(/^left: 3$/, out)
    assert_match(/^Buy more rides\.$/, out)
  end

  def test_console_shows_answers_and_not_pinky_s_or_irb_s_internals
    pnk("new", "ferry")
    out, err, = pnk("console", inside: "ferry", typed: <<~'RUBY')
      id = Passes.issue(rides: 3).value[:pass_id]
      Passes.show_pass(pass_id: id)
      Passes.use_rides(pass_id: id, rides: 9)
    RUBY

    assert_match(/^ok \{.*rides_left.*3\}$/, out)
    assert_match(/^refused :not_enough_rides: needs: the pass has enough rides \(Next: Buy more rides\.\)$/, out)
    refute_match(/Internal|inspect mode/, out + err)
  end

  def test_console_starts_on_an_empty_store
    pnk("new", "ferry")
    write("ferry/app.rb", "#{read("ferry/app.rb")}\nFIRST = Passes.issue(rides: 1).value[:pass_id]\n")
    out, = pnk("console", inside: "ferry", typed: "p Passes.show_pass(pass_id: FIRST).refusal.code\n")

    assert_match(/^:not_found$/, out)
  end

  def test_console_needs_an_app_that_loads
    assert_no_answer(/There is no app\.rb/, "console")
    write("app.rb", "Ferry")
    assert_no_answer(/doesn't load: uninitialized constant Ferry \(NameError, at .*app\.rb:1\)/, "console")
    write("app.rb", "def (")
    assert_no_answer(/doesn't load: .*SyntaxError/m, "console")
    write("app.rb", "require 'no_such_file'")
    assert_no_answer(/no_such_file \(LoadError/, "console")
    write("app.rb", "require 'pinky'\nclass Pass < Pinky::Aggregate\n  field :rides, Float\nend")
    assert_no_answer(/the type must be one of.*app\.rb:3\)\nNext: use one of these types\./, "console")
    assert_no_answer(/takes nothing/, "console", "ferry")
  end

  # A check of nothing must never look like a pass (printfarm, on #55).
  def test_an_app_that_ends_the_program_gives_no_answer
    { "exit" => /SystemExit/, "exit 0" => /SystemExit/, "exit 1" => /SystemExit/, "abort" => /SystemExit/,
      "abort 'no database'" => /no database\n.*SystemExit/, "at_exit { exit 0 }\nexit 0" => /SystemExit/ }.each do |code, words|
      write("app.rb", code)
      assert_no_answer(words, "console")
      assert_no_answer(/, at .*app\.rb:\d\)\nNext: take exit and abort out of app\.rb/, "console")
    end
  end

  def test_an_app_that_runs_out_of_memory_or_stack_gives_no_answer
    { "raise NoMemoryError, 'failed to allocate memory'" => /failed to allocate memory \(NoMemoryError, at .*app\.rb:1\)/,
      "def again = again\nagain" => /stack level too deep \(SystemStackError, at .*app\.rb:1\)/ }.each do |code, words|
      write("app.rb", code)
      assert_no_answer(words, "console")
      assert_no_answer(/\nNext: correct what app\.rb runs/, "console")
    end
  end

  def test_an_app_can_not_change_the_exit_code_as_pnk_ends
    write("app.rb", "at_exit { exit 0 }\nraise 'no'")
    assert_no_answer(/doesn't load: no/, "console")

    write("app.rb", "at_exit { exit 1 }")
    assert_equal 0, pnk("console").last
  end

  # It would end a long check with a code of its own (printfarm, on #57).
  def test_a_thread_of_the_app_can_not_decide_the_exit_code
    ["exit 0", "exit 1", "abort"].each do |ending|
      write("app.rb", "$running = Queue.new\nThread.new { $running.pop; #{ending} }")
      _, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, "HOME" => @folder }, *RUBY, "-e", <<~'RUBY', "#{ROOT}/pinky-cli/exe/pnk", chdir: @folder)
        require "pinky-cli"
        # Stands for a command that runs until the thread ends the program, such as a check.
        Pinky::Internal::CLI::Console.define_singleton_method(:run) { |_| Pinky::Internal::CLI::App.load; $running << 1; sleep }
        pnk = ARGV.shift
        ARGV.replace(["console"])
        load pnk
      RUBY

      assert_equal 2, status.exitstatus, ending
      assert_match(/The program was ended while pnk was running\.\nNext: take exit and abort out of the app/, err)
    end
  end

  # Bundler can install Pinky inside the app's folder, under vendor/bundle (tickoff, on #57).
  def test_an_error_names_the_app_s_own_line_first
    gems = File.join(@folder, "vendor/bundle")
    %w[pinky-core pinky-cli].each do |library|
      FileUtils.mkdir_p("#{gems}/#{library}")
      FileUtils.cp_r(["#{ROOT}/#{library}/lib", *Dir["#{ROOT}/#{library}/exe"]], "#{gems}/#{library}")
    end
    Dir.mkdir(File.join(@folder, "app"))
    write("app.rb", "require 'pinky'\nrequire_relative 'app/passes'")
    write("app/passes.rb", "class Pass < Pinky::Aggregate\n  field :rides, Float\nend")
    _, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, "GEM_PATH" => gems }, RbConfig.ruby, "-I#{gems}/pinky-core/lib", "-I#{gems}/pinky-cli/lib",
                                    "#{gems}/pinky-cli/exe/pnk", "console", chdir: @folder)

    assert_equal 2, status.exitstatus
    assert_match(%r{\(ArgumentError, at app/passes\.rb:2\)}, err)
  end

  # RFC 0013: a file in the wrong place is an app that doesn't load.
  def test_an_app_with_a_file_in_the_wrong_place_gives_no_answer
    pnk("new", "todo")
    File.rename(File.join(@folder, "todo/app/passes/operations/show_pass.rb"), File.join(@folder, "todo/app/passes/aggregates/show_pass.rb"))
    err = assert_no_answer(/doesn't load: Passes::ShowPass, an operation, is defined in app\/passes\/aggregates\/show_pass\.rb/, "console", inside: "todo")

    assert_match(%r{\nNext: move it to app/passes/operations/show_pass\.rb\.\n\z}, err)
  end

  # tickoff's typos, on #58.
  def test_a_typo_shows_ruby_s_own_suggestion_and_a_short_path
    pnk("new", "todo")
    issue = "app/passes/operations/issue.rb"
    good = read("todo/#{issue}")
    write("todo/#{issue}", good.sub("rides, Integer", "rides, Integr"))
    err = assert_no_answer(/#{issue} names .*Integr, which isn't loaded yet\./, "console", inside: "todo")

    assert_match(/\nRuby suggests Integer\.\nNext: /, err)
    refute_includes err, @folder
  end

  # #116: a misspelled keyword is Pinky's own message, which names its line once.
  def test_a_misspelled_keyword_names_the_closest_one
    pnk("new", "todo")
    [["app/passes/operations/issue.rb", "creates Pass", "creats Pass", "Passes::Issue", "creats", "creates"],
     ["app/passes.rb", "exposes :issue", "expses :issue", "Passes", "expses", "exposes"]].each do |file, right, wrong, who, typo, meant|
      good = read("todo/#{file}")
      write("todo/#{file}", good.sub(right, wrong))
      err = assert_no_answer(/keyword #{typo}/, "console", inside: "todo")
      write("todo/#{file}", good)

      assert_match(/\A.*#{who} has no keyword #{typo}, at #{file}:\d+\. Did you mean #{meant}\? \(ArgumentError\)\nNext: write #{meant}\.\n\z/, err)
      refute_match(/NoMethodError|NameError/, err)
    end
  end

  def test_a_syntax_error_has_one_place_and_a_short_path
    pnk("new", "todo")
    file = "todo/app/passes/operations/show_pass.rb"
    write(file, read(file).sub("class ShowPass", "clas ShowPass"))
    err = assert_no_answer(/doesn't load: app\/passes\/operations\/show_pass\.rb:\d+: .*\(SyntaxError\)$/, "console", inside: "todo")

    refute_match(/, at /, err)
    refute_includes err, @folder
  end

  def test_help_is_an_answer
    %w[help -h --help].each do |asked|
      out, err, code = pnk(asked)

      assert_equal [0, ""], [code, err], asked
      assert_equal <<~TEXT, out, asked
        pnk new NAME                Create an app with one small module.
        pnk check [MODULE]          Search and prove the app's rules, and say what was found.
        pnk explain [MODULE]        Say what a module does, what it refuses, and how strongly its rules hold.
        pnk diff BASE               Compare the contracts with another commit's, and say what is breaking or weaker.
        pnk console                 Open a Ruby prompt with the app loaded, on an empty store.
        pnk export tla [AGGREGATE]  Write the first spec of each module, or of one aggregate, in TLA+, from the code.
        pnk spec [MODULE]           Check a spec against its requirements with TLC, before or after its code.
        pnk help                    List the commands. Also -h and --help.
      TEXT
    end
  end

  def test_a_command_that_does_not_exist
    assert_no_answer(/pnk needs a command. It has:\n.*pnk new NAME/)
    assert_no_answer(/pnk has no command chekc/, "chekc")
  end

  # There, Ruby gives the folder's path in another encoding than the paths of the files it loads (#306).
  def test_a_folder_with_an_accent_is_read_under_the_locale_c
    env = { "LC_ALL" => "C" }
    Dir.mkdir(File.join(@folder, "caf\u00e9"))
    pnk("new", "ferry", inside: "caf\u00e9")
    inside = "caf\u00e9/ferry"
    %w[check explain].each do |command|
      out, err, code = pnk(command, inside:, env:)
      assert_equal [0, ""], [code, err], command + out
    end

    # The app's own error, by its place in the app.
    write("#{inside}/app.rb", "#{read("#{inside}/app.rb")}File.read(\"\#{Dir.pwd}/none.yml\")\n")
    assert_no_answer(/\AThe app doesn't load: No such file .* none\.yml \(Errno::ENOENT, at app\.rb:\d+\)$/, "check", inside:, env:)
  end
end
