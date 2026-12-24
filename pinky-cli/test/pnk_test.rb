# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky"

# Runs pnk as a person does, in a folder of its own.
class PnkTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  RUBY = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze

  def setup = @folder = Dir.mktmpdir("pnk")
  def teardown = FileUtils.remove_entry(@folder)

  def pnk(*arguments, inside: ".", typed: "")
    # HOME, so that the settings of whoever runs the tests don't reach irb.
    Open3.capture3({ "HOME" => @folder }, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", *arguments, chdir: File.join(@folder, inside), stdin_data: typed)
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
  end

  def test_a_new_app_passes_its_tests
    out, err, code = pnk("new", "ferry")
    assert_equal [0, ""], [code, err]
    assert_match(/Created ferry.*^Next: cd ferry/m, out)

    out, _, status = Open3.capture3(*RUBY, "test/passes_test.rb", chdir: File.join(@folder, "ferry"))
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

  def test_a_command_that_does_not_exist
    assert_no_answer(/pnk needs a command. It has:\n.*pnk new NAME/)
    assert_no_answer(/pnk has no command check/, "check")
  end
end
