# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky-cli"
require_relative "../../pinky-core/test/support/plain_ruby"

# `pnk check` and `pnk diff BASE --ratchet` work out what a contract file remembers each on their own (RFC 0016, "The
# ratchet"): the first from the file there is, the second from the base commit's. Both run here, on the app that `pnk new`
# creates, so that they are seen to give the same list, change after change.
class RatchetCheckTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "#{ROOT}/pinky-cli/exe/pnk"].freeze
  Contract = Pinky::Internal::Contract
  GIT = { "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_SYSTEM" => File::NULL,
          "GIT_CONFIG_COUNT" => "2", "GIT_CONFIG_KEY_0" => "maintenance.auto", "GIT_CONFIG_VALUE_0" => "false", "GIT_CONFIG_KEY_1" => "gc.auto", "GIT_CONFIG_VALUE_1" => "0",
          "GIT_AUTHOR_NAME" => "t", "GIT_AUTHOR_EMAIL" => "t@example.com", "GIT_COMMITTER_NAME" => "t", "GIT_COMMITTER_EMAIL" => "t@example.com" }.freeze
  MODULE = "app/passes.rb"
  USE = "app/passes/operations/use_rides.rb"
  FLOW = "app/passes/flows/ride.rb"
  REMEMBERS = /its contract file remembers/

  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk-ratchet-check"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/template/.", @folder)
    change(USE, "min: 1", "min: 1, max: 9")
    git("init", "-q", "-b", "main")
    check
    land("the base")
  end

  def teardown = FileUtils.remove_entry(@folder)

  def git(*arguments)
    out, status = Open3.capture2e(GIT, "git", "-C", @folder, *arguments)
    assert status.success?, out
    out
  end

  # A check that brings the signatures up to date passes the second time.
  def check(again: true)
    out, status = Open3.capture2e({ **PlainRuby::ENVIRONMENT, "HOME" => @folder }, *PNK, "check", chdir: @folder)
    return check(again: false) if again && out.include?("this check brought them up to date")

    assert_equal 0, status.exitstatus, out
  end

  # The ratchet of the change, once pnk check has written its contracts and they are committed. What the file remembers
  # is never refused.
  def ratchet
    git("add", "-A")
    git("commit", "-q", "--allow-empty", "-m", "the change")
    out, err, status = Open3.capture3(GIT, *PNK, "diff", "main", "--ratchet", chdir: @folder)
    refute_match REMEMBERS, out, out + err
    assert_includes [0, 1], status.exitstatus, out + err
    out
  end

  # The change becomes the base of the next one.
  def land(message)
    git("add", "-A")
    git("commit", "-q", "--allow-empty", "-m", message)
    git("branch", "-f", "main", "HEAD") unless git("branch", "--show-current").strip == "main"
  end

  def write(file, text)
    FileUtils.mkdir_p(File.dirname("#{@folder}/#{file}"))
    File.write("#{@folder}/#{file}", text)
  end

  def change(file, from, to)
    text = File.read("#{@folder}/#{file}")
    assert_includes text, from
    write(file, text.sub(from) { to })
  end

  def rides
    contract = Contract.read(File.read("#{@folder}/contracts/passes.json"), "Passes")
    contract.calls.find { |call| call.name == "use_rides" }.inputs.find { |input| input.name == "rides" }
  end

  # One change, checked, committed and judged, that then becomes the base.
  def step(message)
    yield
    check
    said = ratchet
    land(message)
    said
  end

  def test_a_call_that_moves_between_everyone_and_flows
    git("switch", "-q", "-c", "work")
    step("a narrower limit") { change(USE, "max: 9", "max: 5") }
    assert_equal [[1, 2, 4, 5], [8, 9]], [rides.tried, rides.not_allowed]

    said = step("only a flow calls it") do
      write(FLOW, "module Passes\n  class Ride < Pinky::Flow\n    part UseRides\n  end\nend\n")
      change(MODULE, "exposes :issue, :use_rides, :show_pass", "exposes :issue, :ride, :show_pass\n  exposes :use_rides, to: :flows")
    end
    assert_match(/^breaking  Passes: use_rides: it was exposed to everyone, and is now exposed to flows$/, said)
    assert_equal [nil, nil], [rides.tried, rides.not_allowed]

    step("callers again") do
      FileUtils.rm_f("#{@folder}/#{FLOW}")
      change(MODULE, "exposes :issue, :ride, :show_pass\n  exposes :use_rides, to: :flows", "exposes :issue, :use_rides, :show_pass")
    end
    assert_equal [[1, 2, 4, 5], nil], [rides.tried, rides.not_allowed]
  end

  def test_an_input_whose_type_changes
    git("switch", "-q", "-c", "work")
    change(USE, "input.rides <= pass.rides_left", "input.rides.to_i <= pass.rides_left")
    change(USE, "RidesUsed.new(rides: input.rides)", "RidesUsed.new(rides: input.rides.to_i)")
    change("app/passes/aggregates/pass.rb", "refusal: :not_enough_rides", "refusal: :not_enough_rides, accept: :searched, because: \"a text can be a number\"")
    step("a narrower limit") { change(USE, "max: 9", "max: 5") }
    said = step("a text") { change(USE, "field :rides, Integer, min: 1, max: 5", "field :rides, String") }
    assert_match(/^breaking  Passes: use_rides: the input rides was Integer, and is now String$/, said)
    assert_equal [["", "a"], nil], [rides.tried, rides.not_allowed]

    step("a number again") { change(USE, "field :rides, String", "field :rides, Integer, min: 1, max: 5") }
    assert_equal [[1, 2, 4, 5], nil], [rides.tried, rides.not_allowed]
  end

  # Two commits in one change: the ratchet starts from the base commit, and pnk check from the file of the first.
  def test_two_limits_in_one_change
    git("switch", "-q", "-c", "work")
    change(USE, "max: 9", "max: 5")
    check
    git("add", "-A")
    git("commit", "-q", "-m", "down to 5")
    change(USE, "max: 5", "max: 7")
    check
    assert_match(/^Nothing goes backwards/, ratchet)
    assert_equal [[1, 2, 6, 7], [8, 9]], [rides.tried, rides.not_allowed]
  end

  KEEP = "    tried_values:\n      - { input: use_rides.rides, keep: [8, 9], because: \"a group of 9 still comes\" }\n"

  # RFC 0016: keep: has the search go on trying 8 and 9 once the limit is 20, and the twin without it, where they are lost.
  def test_keep_has_the_search_try_the_values_again
    git("switch", "-q", "-c", "work")
    change(USE, "max: 9", "max: 20")
    check
    said = ratchet
    assert_match(/^weakening  Passes: use_rides: the search no longer tries 8, 9 for the input rides, which its limits allow\n.*\n.*\n  Next: to go on trying them, a change of its own adds this under ratchet: Passes: in pinky\.yml, and a person approves it: tried_values: \[\{ input: use_rides\.rides, keep: \[8, 9\], because: "…" \}\]\. If this is meant, the same with lose: \[8, 9\] in place of keep: lets them go\. Else change the code back\.$/, said)
    git("reset", "-q", "--hard", "main")

    write("pinky.yml", "ratchet:\n  Passes:\n#{KEEP}")
    assert_match(/^defining  the change: it is a defining change: pinky\.yml$/, step("keep 8 and 9") {})
    assert_match(/^Nothing goes backwards/, step("a wider limit") { change(USE, "max: 9", "max: 20") })
    assert_equal [1, 2, 8, 9, 19, 20], rides.tried

    # A kept value that the limits don't allow isn't given: a call with it would be refused before any guard.
    step("a narrower limit") { change(USE, "max: 20", "max: 8") }
    assert_equal [[1, 2, 7, 8], [9, 19, 20]], [rides.tried, rides.not_allowed]
  end

  # RFC 0023: a kept value counts as tried only when a chosen input has it. Of the 6 inputs once the limit is 20, the search
  # chooses 19, 1 and 2 with inputs: 3, and 19, 1, 2, 8 and 9 with inputs: 5.
  def kept_in_part(most)
    git("switch", "-q", "-c", "work")
    write("pinky.yml", "search:\n  inputs: #{most}\nratchet:\n  Passes:\n    search: { inputs: #{most}, because: \"a test\" }\n#{KEEP}")
    step("keep 8 and 9, with fewer inputs") {}
    step("a wider limit") { change(USE, "max: 9", "max: 20") }
  end

  def test_a_kept_value_that_no_chosen_input_has
    said = kept_in_part(3)
    assert_match(/^weakening  Passes: use_rides: the search no longer tries 8, 9 for the input rides, which its limits allow\n.*\n  Next: raise inputs: in pinky\.yml, .*\n#{Regexp.escape("  This goes backwards, and no entry under ratchet: in pinky.yml lets it.")}\n  Next: raise inputs: above 3 for Passes in pinky\.yml, in a change of its own\. keep: gives 8, 9 back to use_rides\.rides, but the search tries a call in part, and no input that it chose has them\.$/, said)
    assert_equal [1, 2, 19], rides.tried
  end

  def test_the_twin_a_kept_value_that_a_chosen_input_has
    assert_match(/^Nothing goes backwards/, kept_in_part(5))
    assert_equal [1, 2, 8, 9, 19], rides.tried
  end

  # pnk check can't give a value to a call that it doesn't know. The twin is the test above, with use_rides.rides.
  def test_keep_of_no_input_that_anyone_calls_stops_the_check
    write("pinky.yml", "ratchet:\n  Passes:\n    tried_values:\n      - { input: show_pass.rides, keep: [8], because: \"a test\" }\n")
    out, status = Open3.capture2e({ **PlainRuby::ENVIRONMENT, "HOME" => @folder }, *PNK, "check", chdir: @folder)
    assert_equal 2, status.exitstatus, out
    assert_match(/^pinky\.yml, line 4: tried_values: keep: 8 for the input show_pass\.rides names no whole-number input of a call that anyone may call in Passes\.\nNext: write the call and its input as pnk diff prints them, such as input: use_rides\.rides\.$/, out)
  end
end
