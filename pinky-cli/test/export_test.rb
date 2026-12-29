# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# `pnk export tla`, run as a person does in a copy of the ferry company's app (RFC 0016, "Exporting a slice", #178). What the
# files say is tested in pinky-tla.
class PnkExportTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = "#{ROOT}/pinky-cli/exe/pnk"
  LIBRARIES = %w[core cli tla].map { |name| "-I#{ROOT}/pinky-#{name}/lib" }.freeze

  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk export"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry/.", @folder)
  end

  def teardown = FileUtils.remove_entry(@folder)

  def path(file) = File.join(@folder, file)
  def files = Dir.glob("**/*.{tla,cfg}", base: @folder).sort

  def pnk(*arguments, libraries: LIBRARIES, env: {})
    out, err, status = Open3.capture3(env, RbConfig.ruby, *libraries, PNK, *arguments, chdir: @folder)
    [out, err, status.exitstatus]
  end

  # There is no answer: exit code 2, nothing written, and one last line that says what to do.
  def assert_no_answer(words, *arguments, **)
    before = files
    out, err, code = pnk(*arguments, **)

    assert_equal [2, ""], [code, out]
    assert_match(words, err)
    assert_match(/\nNext: .+\.\n\z/, err)
    assert_equal 1, err.scan("Next: ").size
    assert_equal before, files
    err
  end

  def test_it_writes_the_spec_and_its_values
    out, err, code = pnk("export", "tla", "Crossings::Sailing")

    assert_equal [0, ""], [code, err]
    assert_match(%r{\ACreated spec/Crossings\.tla and spec/Crossings\.cfg\..*\nNext: read spec/Crossings\.tla}, out)
    assert_equal %w[spec/Crossings.cfg spec/Crossings.tla], files
    assert_match(/\A---- MODULE Crossings ----$/, File.read(path("spec/Crossings.tla")))
    assert_match(/^INIT Init\nNEXT Next$/, File.read(path("spec/Crossings.cfg")))
    # Nothing of this machine is in it.
    refute_includes File.read(path("spec/Crossings.tla")), @folder
  end

  def test_it_never_writes_over_a_spec
    %w[tla cfg].each do |type|
      FileUtils.mkdir_p(path("spec"))
      File.write(path("spec/Crossings.#{type}"), "mine")
      err = assert_no_answer(%r{spec/Crossings\.#{type} exists already}, "export", "tla", "Crossings::Sailing")

      assert_equal "mine", File.read(path("spec/Crossings.#{type}"))
      # Its next step works.
      _, err, code = pnk(*err[/pnk (export .*)\.$/, 1].split)
      assert_equal [0, ""], [code, err]
      assert_includes files, "tmp/spec/Crossings.tla"
      FileUtils.rm_r([path("spec"), path("tmp")])
    end
  end

  def test_to_names_another_folder_before_or_after_the_aggregate
    assert_equal 0, pnk("export", "tla", "--to", "a/b", "Crossings::Sailing").last
    assert_equal 0, pnk("export", "tla", "Passes::Pass", "--to", "c").last
    assert_equal %w[a/b/Crossings.cfg a/b/Crossings.tla c/Passes.cfg c/Passes.tla], files
  end

  def test_what_was_not_followed_is_listed_with_its_line
    pass = path("app/passes/aggregates/pass.rb")
    File.write(pass, File.read(pass).sub("{ |pass| pass.rides_left >= 0 }", "{ |pass| pass.rides_left.digits.any? }"))
    line = File.readlines(pass).index { |text| text.include?("digits") } + 1
    out, _, code = pnk("export", "tla", "Passes::Pass")

    assert_equal 0, code
    assert_match(%r{^  a rule of Passes::Pass: "a pass never has fewer than zero rides left", at app/passes/aggregates/pass\.rb:#{line}: Integer#digits}, out)
    assert_match(/^Next: write each of these by hand/, out)
  end

  # The prover stops it there, as it does any code that fails, so it decides neither the exit code nor what is written.
  def test_code_that_ends_the_program_is_not_followed
    issue = path("app/passes/operations/issue.rb")
    good = File.read(issue)
    ["exit", "exit 1", "exit!", "abort", "raise 'no'"].each_with_index do |ending, at|
      File.write(issue, good.sub("def decide(input) = ", "def decide(input)\n      #{ending}\n      ").sub(/^(\s+\[PassIssued.*)$/, "\\1\n    end"))
      line = File.readlines(issue).index { |text| text.strip == ending } + 1
      out, err, code = pnk("export", "tla", "Passes::Pass", "--to", "of/#{at}")

      assert_equal [0, ""], [code, err], ending
      assert_match(%r{^  what Passes::Issue does to rides_left, at app/passes/operations/issue\.rb:#{line}: it (?:fails there|ends the program)}, out, ending)
      assert_match(/^Next: write each of these by hand/, out)
    end
  end

  # `pinky.yml` says how far the module is searched, and the spec is tried as far.
  def test_the_bounds_are_those_of_the_module
    File.write(path("pinky.yml"), "search:\n  modules:\n    Passes:\n      steps: 3\n      per_kind: 1\n")

    pnk("export", "tla", "Passes::Pass")
    assert_match(/TLCGet\("level"\) <= 3$/, File.read(path("spec/Passes.tla")))
    assert_match(/^  PassIds = \{pass_id_1\}$/, File.read(path("spec/Passes.cfg")))
    File.write(path("pinky.yml"), "search:\n  step: 3\n")
    assert_no_answer(/Pinky knows no key step/, "export", "tla", "Crossings::Sailing")
  end

  def test_what_it_does_not_take
    [[], %w[tla], %w[dot Crossings::Sailing], %w[Crossings::Sailing], %w[tla A B], %w[tla A --to], %w[tla --to a], %w[tla A --to --to], %w[tla A --depth 1], %w[tla -x]].each do |rest|
      assert_no_answer(/pnk export takes tla and the name of one aggregate/, "export", *rest)
    end
  end

  def test_an_aggregate_that_does_not_exist
    assert_no_answer(/no aggregate Sailing\. Did you mean Crossings::Sailing\?\nNext: write the full name of one: Crossings::Sailing, Passes::Pass\./, "export", "tla", "Sailing")
    assert_no_answer(/Did you mean Passes::Pass\?/, "export", "tla", "Passes::Pas")
    # An operation isn't one.
    assert_no_answer(/no aggregate Crossings::Board\./, "export", "tla", "Crossings::Board")
  end

  # Without Bundler, whose bundle has it here.
  def test_an_app_without_pinky_tla_is_told_to_add_it
    assert_no_answer(/needs the gem pinky-tla.*\nNext: add gem "pinky-tla"/, "export", "tla", "Passes::Pass",
                     libraries: LIBRARIES.first(2), env: { "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLER_SETUP" => nil })
  end

  def test_an_app_that_does_not_load_or_a_folder_that_can_not_be_made
    File.write(path("notes"), "")
    assert_no_answer(/The spec can't be written: /, "export", "tla", "Passes::Pass", "--to", "notes/spec")
    File.write(path("app.rb"), "raise 'no database'")
    assert_no_answer(/doesn't load: no database/, "export", "tla", "Passes::Pass")
  end
end
