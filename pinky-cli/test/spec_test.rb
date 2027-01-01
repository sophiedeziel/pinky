# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../pinky-core/test/support/plain_ruby"
require_relative "../../pinky-tla/test/support/recorded_java"

# `pnk spec`, run as a person does in a copy of the ferry company's app, on the spec that pnk export tla wrote (RFC 0016, "Checking a
# spec", #180). What it finds in a spec is tested in pinky-tla.
class PnkSpecTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = "#{ROOT}/pinky-cli/exe/pnk"
  LIBRARIES = %w[core cli tla].map { |name| "-I#{ROOT}/pinky-#{name}/lib" }.freeze

  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk spec"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry/.", @folder)
  end

  def teardown = FileUtils.remove_entry(@folder)

  def path(file) = File.join(@folder, file)

  def pnk(*arguments)
    RecordedJava.across do |option, more|
      out, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, **more }, RbConfig.ruby, *LIBRARIES, option, PNK, *arguments, chdir: @folder)
      [out, err, status.exitstatus]
    end
  end

  def exported
    out, err, code = pnk("export", "tla", "Crossings::Sailing")
    assert_equal 0, code, out + err
  end

  def test_it_checks_the_exported_spec_and_saves_the_result
    exported
    out, err, code = pnk("spec")

    assert_equal [0, ""], [code, err]
    assert_match(%r{\Aspec/Crossings\.tla: no rule is broken, and every action ran, within 5 steps\. TLC saw [\d,]+ states\.\n}, out)
    assert_match(%r{^Saved in spec/Crossings\.result\.json\.\nNext: .+\.\n\z}, out)
    saved = JSON.parse(File.read(path("spec/Crossings.result.json")))
    assert_equal [0, "Crossings", %w[Crossings.cfg Crossings.tla]], saved.values_at("exit_code", "spec").push(saved["files"].keys)
    # By its name too.
    assert_equal 0, pnk("spec", "Crossings").last
  end

  def test_a_broken_rule_is_exit_code_1_and_is_saved
    exported
    spec = path("spec/Crossings.tla")
    File.write(spec, File.read(spec).sub(/^  \/\\ full:: .*$/, "  /\\ full:: TRUE"))
    out, err, code = pnk("spec", "Crossings")

    assert_equal [1, ""], [code, err]
    # A part of a flow stores too many before the flow ends: that is found first, where the call is made.
    assert_match(/\Aspec\/Crossings\.tla: a call of \w+ breaks Sailing_1 after its part Board, within 5 steps\. The shortest run to the state where that call is made:\n  1\. Init\n/, out)
    assert_match(/\nNext: change \w+ so that it refuses that call, or change Sailing_1\. Then run pnk spec again\.\n\z/, out)
    assert_equal [1, ["Sailing_1"]], JSON.parse(File.read(path("spec/Crossings.result.json"))).values_at("exit_code", "broken")
  end

  # No answer saves nothing, so a result that was saved before is still about the files that it names.
  def test_no_answer_is_exit_code_2_and_saves_nothing
    exported
    config = path("spec/Crossings.cfg")
    File.write(config, "#{File.read(config)}VIEW sailing\n")
    out, err, code = pnk("spec")

    assert_equal [2, ""], [code, out]
    assert_match(%r{\Aspec/Crossings\.cfg:\d+: VIEW sailing would change what TLC checks.*\nNext: take it out of spec/Crossings\.cfg\.\n\z}, err)
    refute_path_exists path("spec/Crossings.result.json")
  end

  # A filter beside the two lists in Next could hide a call that never runs, so it is no answer. Its twin is the spec as exported.
  def test_a_filter_in_next_is_exit_code_2
    exported
    spec = path("spec/Crossings.tla")
    text = File.read(spec)
    File.write(spec, text.sub("Next == Operations \\/ Environment", "Next == (Operations \\/ Environment) /\\ sailing = <<>>").tap { |filtered| refute_equal text, filtered })
    out, err, code = pnk("spec")

    assert_equal [2, ""], [code, out]
    assert_match(%r{\A.*\n  spec/Crossings\.tla:\d+: Next has to be Operations \\/ Environment, and nothing else}m, err)
    assert_match(/\nNext: .+\.\n\z/, err)
    refute_path_exists path("spec/Crossings.result.json")
  end

  def test_what_it_refuses_before_any_check
    { %w[spec Nowhere] => %r{\AThere is no spec/Nowhere\.tla, so the module Nowhere has no spec\.\nNext: .+\.\n\z},
      %w[spec] => %r{\AThere is no spec in spec/\.\nNext: .+\.\n\z},
      %w[spec Crossings Passes] => /\Apnk spec takes the name of one module at most\.\nNext: write pnk spec/,
      %w[spec --all] => /\Apnk spec takes the name of one module at most/,
      %w[spec --fetch-java] => /\Apnk spec takes the name of one module at most/ }.each do |arguments, words|
      out, err, code = pnk(*arguments)

      assert_equal [2, ""], [code, out], arguments.join(" ")
      assert_match(words, err)
    end
  end
end
