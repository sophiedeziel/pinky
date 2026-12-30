# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../pinky-core/test/support/plain_ruby"

# The signatures of an app (RFC 0010). Constants stay once they are defined, so each app loads in a Ruby of its own.
class SignaturesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  SUPPORT = File.expand_path("support", __dir__)
  TEMPLATE = "#{ROOT}/pinky-cli/template"
  RUBY = [RbConfig.ruby, "-w", "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze
  NOTHING = { created: [], updated: [], removed: [], changed: false, stale: false }.freeze

  def setup = @folder = Dir.mktmpdir("pinky-signatures")
  def teardown = FileUtils.remove_entry(@folder)

  # The app that `pnk new` creates, or the ferry company in support/, which has a machine, flows and listings.
  def app(from = TEMPLATE) = FileUtils.cp_r("#{from}/.", @folder)
  def ferry = app("#{SUPPORT}/ferry")

  def path(file) = File.join(@folder, file)
  def read(file) = File.binread(path(file))

  def edit(file, from, to)
    text = File.read(path(file))
    assert_includes text, from
    File.write(path(file), text.gsub(from, to))
  end

  def generate(before = "")
    Open3.capture3(PlainRuby::ENVIRONMENT, *RUBY, "-rpinky-cli", "-e", <<~RUBY, @folder)
      #{before}
      written = Pinky::Internal::Signatures.write(ARGV[0])
      print Marshal.dump({ **written.to_h, changed: written.changed?, stale: written.stale? })
    RUBY
  end

  def write_signatures(before = "")
    out, err, status = generate(before)
    assert_predicate status, :success?, err
    assert_empty err
    Marshal.load(out)
  end

  def steep
    out, status = Open3.capture2e({ "BUNDLE_GEMFILE" => "#{ROOT}/Gemfile" }, "bundle", "exec", "steep", "check", "--no-daemon",
                                  "--log-level=fatal", chdir: @folder)
    [out, status.success?]
  end

  def test_a_new_app_s_signatures_to_the_byte
    app

    assert_equal({ **NOTHING, created: ["sig/pinky/passes.rbs"], changed: true }, write_signatures)
    assert_equal File.binread("#{SUPPORT}/passes.rbs"), read("sig/pinky/passes.rbs")
  end

  def test_the_signatures_of_flows_listings_and_a_machine_to_the_byte
    ferry
    FileUtils.rm_r(path("sig/pinky"))
    write_signatures

    %w[crossings passes].each do |name|
      assert_equal File.binread("#{SUPPORT}/ferry/sig/pinky/#{name}.rbs"), read("sig/pinky/#{name}.rbs")
    end
  end

  def test_a_second_run_writes_nothing
    app
    write_signatures
    long_ago = Time.at(0)
    File.utime(long_ago, long_ago, path("sig/pinky/passes.rbs"))

    assert_equal NOTHING, write_signatures
    # As pnk does it: app.rb first.
    assert_equal NOTHING, write_signatures("require File.join(ARGV[0], 'app.rb')")
    assert_equal long_ago, File.mtime(path("sig/pinky/passes.rbs"))
  end

  def test_a_changed_field_changes_the_file
    app
    write_signatures
    edit "app/passes/events.rb", "class PassIssued < Pinky::Event\n", "class PassIssued < Pinky::Event\n    field :holder, String\n"

    assert_equal({ **NOTHING, updated: ["sig/pinky/passes.rbs"], changed: true, stale: true }, write_signatures)
    assert_includes read("sig/pinky/passes.rbs"), "def initialize: (holder: String, rides: Integer) -> void"
  end

  def test_the_file_of_a_module_that_is_gone_is_removed_and_the_app_s_own_stay
    ferry
    FileUtils.rm_r([path("app/crossings.rb"), path("app/crossings")])
    File.write(path("sig/pinky/mine.rbs"), "# mine\n")

    assert_equal({ **NOTHING, removed: ["sig/pinky/crossings.rbs"], changed: true, stale: true }, write_signatures)
    assert_equal %w[mine.rbs passes.rbs], Dir.children(path("sig/pinky")).sort
    assert_path_exists path("sig/crossings.rbs")
  end

  # Half a file could be too short to be known as Pinky's, and the next run would refuse it.
  def test_a_run_that_is_killed_while_it_writes_leaves_the_old_file_whole
    app
    write_signatures
    old = read("sig/pinky/passes.rbs")
    edit "app/passes/events.rb", "class PassIssued < Pinky::Event\n", "class PassIssued < Pinky::Event\n    field :holder, String\n"
    _, _, status = generate("def File.binwrite(file, text) = (super(file, text[0, 5]); Process.kill(:KILL, Process.pid); sleep)")

    assert_equal Signal.list["KILL"], status.termsig
    assert_equal old, read("sig/pinky/passes.rbs")
    assert_equal ["sig/pinky/passes.rbs"], write_signatures[:updated]
    assert_includes read("sig/pinky/passes.rbs"), "holder: String"
  end

  def test_a_file_that_pinky_did_not_write_is_never_written_over
    app
    FileUtils.mkdir_p(path("sig/pinky"))
    File.write(path("sig/pinky/passes.rbs"), "# mine\n")
    _, err, status = generate

    refute_predicate status, :success?
    assert_match(%r{sig/pinky/passes\.rbs isn't a file that Pinky wrote.*\nNext: move it to sig/}, err)
    assert_equal "# mine\n", read("sig/pinky/passes.rbs")
  end

  def test_an_app_that_is_not_declared_whole_writes_nothing
    app
    edit "app/passes/operations/issue.rb", "    emits PassIssued\n", ""
    _, err, status = generate

    refute_predicate status, :success?
    assert_match(/Passes::Issue names no event/, err)
    refute_path_exists path("sig")
  end

  def test_steep_passes_on_a_new_app
    app
    write_signatures
    out, passed = steep

    assert passed, out
  end

  def test_steep_finds_a_mistyped_name_in_a_guard_a_flow_s_rule_and_a_listing
    ferry
    FileUtils.cp("#{TEMPLATE}/Steepfile", @folder)
    out, passed = steep
    assert passed, out

    edit "app/crossings/operations/board.rb", "input.passengers <=", "input.pasengers <="
    edit "app/crossings/flows/board_with_pass.rb", "after.pass.rides_left", "after.pass.rides"
    edit "app/crossings/listings/sailings_with_room.rb", "input.passengers }", "input.rides }"
    out, passed = steep

    refute passed
    { "operations/board.rb" => "pasengers", "flows/board_with_pass.rb" => "rides", "listings/sailings_with_room.rb" => "rides" }
      .each { |file, name| assert_match(/#{Regexp.escape(file)}:\d+:\d+: \[error\] .*does not have method `#{name}`/, out) }
  end

  def test_a_constant_that_the_module_removed_is_left_out
    app
    edit("app/passes.rb", "  exposes", "  GUARDED = 5\n  remove_const(:GUARDED)\n  exposes")
    write_signatures

    assert_equal File.binread("#{SUPPORT}/passes.rbs"), read("sig/pinky/passes.rbs")
  end
end
