# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "digest"
require "pinky-cli"

# `pnk diff BASE --ratchet` in the modules without a spec (#184; RFC 0016, "The ratchet", "Loosening it" and "Defining and
# implementing are separate"). Each case of the issue comes with its twin, which passes. The contract files are written here
# as a check writes them, so no test runs a search.
class RatchetTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "#{ROOT}/pinky-cli/exe/pnk"].freeze
  Contract = Pinky::Internal::Contract
  GIT = { "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_SYSTEM" => File::NULL,
          "GIT_CONFIG_COUNT" => "2", "GIT_CONFIG_KEY_0" => "maintenance.auto", "GIT_CONFIG_VALUE_0" => "false", "GIT_CONFIG_KEY_1" => "gc.auto", "GIT_CONFIG_VALUE_1" => "0",
          "GIT_AUTHOR_NAME" => "t", "GIT_AUTHOR_EMAIL" => "t@example.com", "GIT_COMMITTER_NAME" => "t", "GIT_COMMITTER_EMAIL" => "t@example.com" }.freeze
  BACKWARDS = "  This goes backwards, and no entry under ratchet: in pinky.yml lets it."

  def setup
    @repository = File.realpath(Dir.mktmpdir("pnk-ratchet"))
    @app = "#{@repository}/apps/ferry"
    write("app.rb", "raise 'pnk diff loaded the app'\n")
    git("init", "-q", "-b", "main", at: @repository)
    save(contract)
    commit("the base")
    git("switch", "-q", "-c", "work")
  end

  def teardown = FileUtils.remove_entry(@repository)

  def git(*arguments, at: @app)
    out, status = Open3.capture2e(GIT, "git", "-C", at, *arguments)
    assert status.success?, out
    out
  end

  def commit(message)
    git("add", "-A", at: @repository)
    git("commit", "-q", "--allow-empty", "-m", message)
  end

  # What the branch has becomes the base of the next change.
  def land(message)
    commit(message)
    git("switch", "-q", "main")
    git("merge", "-q", "--ff-only", "work")
    git("switch", "-q", "work")
  end

  def write(file, text)
    FileUtils.mkdir_p(File.dirname("#{@app}/#{file}"))
    File.write("#{@app}/#{file}", text)
  end

  def ratchet(*arguments)
    out, err, status = Open3.capture3(GIT, *PNK, "diff", "main", "--ratchet", *arguments, chdir: @app)
    [out, err, status.exitstatus]
  end

  # The report, once its exit code is the one expected.
  def judged(expected)
    out, err, code = ratchet
    assert_equal expected, code, out + err
    expected == 2 ? assert_empty(out) : assert_empty(err)
    expected == 2 ? err : out
  end

  def rides(max: 10, tried: [1, 2, max - 1, max], not_allowed: nil, given: nil)
    Contract::Field.new(name: "rides", type: "Integer", of: nil, min: 1, max:, tried:, not_allowed:, given:)
  end

  def rule(sentence, on: "Pass", level: "proved", kind: "invariant")
    accept = level unless level == "proved"
    Contract::Rule.new(on:, kind:, sentence:, level:, refusal: nil, accept:, because: (accept && "the fare table"))
  end

  def contract(inputs: [rides], rules: [rule("a pass never has fewer than zero rides left")], steps: 5, in_part: nil, most: 10_000)
    call = Contract::Call.new(name: "use_rides", kind: "operation", to: "everyone", in_part:, inputs:, answers: [], guards: [], refusals: ["invalid_input"], parts: nil, answered: nil)
    search = Contract::Search.new(steps:, per_kind: 2, states: 200_000, inputs: most, values: "field_limits_and_samples", exhausted: in_part.nil?, steps_covered: steps)
    Contract.new(format: Contract::FORMAT, module: "Passes", calls: [call], rules:, search:, constants: [], aggregates: [], events: [])
  end

  def save(contract) = write("contracts/passes.json", contract.to_s)

  def allow(entries) = write("pinky.yml", "ratchet:\n  Passes:\n#{entries.gsub(/^/, "    ")}")

  LOSE = "tried_values:\n  - { input: use_rides.rides, lose: [9, 10], because: \"nobody uses more than 8 rides\" }\n"

  # #145: a wrong value at 10 passes every search once the limit is 20, so 9 and 10 have to be tried still.
  def test_a_widened_limit_that_drops_tried_values_goes_backwards
    save(contract(inputs: [rides(max: 20)]))
    commit("a widened limit")
    said = judged(1)
    assert_match(/^weakening  Passes: use_rides: the search no longer tries 9, 10 for the input rides, which its limits allow\n  This may leave 1 rule weaker: .*\n#{BACKWARDS}\n  Next: to go on trying them, a change of its own adds this under ratchet: Passes: in pinky.yml, .*: tried_values: \[\{ input: use_rides\.rides, keep: \[9, 10\], because: "…" \}\]\. If this is meant, the same with lose: \[9, 10\] in place of keep: lets them go\. Else change the code back\.$/, said)
    assert_match(/^The ratchet fails: 1 weakening that no entry in pinky.yml lets go, listed above\. .*\nNext: do what the Next: line of each one says, from the first\.\n\z/, said)
  end

  def test_the_twin_a_widened_limit_whose_loss_pinky_yml_allows
    allow(LOSE)
    land("the loss, approved")
    save(contract(inputs: [rides(max: 20)]))
    commit("a widened limit")
    said = judged(0)
    assert_match(/^weakening  Passes: use_rides: the search no longer tries 9, 10 .*\n  This may leave 1 rule weaker: .*\n  Allowed by pinky.yml, at line 4: tried_values: lose: 9, 10 for the input use_rides.rides, because: nobody uses more than 8 rides$/, said)
    assert_match(/^done  Passes: tried_values: lose: 9, 10 for the input use_rides.rides, at line 4 of pinky.yml, has done its work\n  Next: delete it, in a change of its own/, said)
    assert_match(/^Nothing goes backwards, in \d changes, listed above\. [^\n]*\n\z/, said)
  end

  # RFC 0016: from 10 to 2, then to 20. The second change loses 9 and 10, which only the first remembered.
  def test_a_limit_from_10_to_2_then_to_20
    save(contract(inputs: [rides(max: 2, tried: [1, 2], not_allowed: [9, 10])]))
    commit("down to 2")
    assert_match(/^Nothing goes backwards/, judged(0))
    land("down to 2")

    save(contract(inputs: [rides(max: 20)]))
    commit("up to 20")
    assert_match(/^weakening  Passes: use_rides: the search no longer tries 9, 10 for the input rides, which its limits allow\n  This may leave .*\n#{BACKWARDS}$/, judged(1))

    # The twin: back to 10, where 9 and 10 are tried again.
    save(contract)
    commit("back to 10")
    assert_match(/^Nothing goes backwards/, judged(0))
  end

  # #161: two aggregates with one sentence. An approval for one says nothing of the other.
  def test_two_rules_with_one_sentence
    save(contract(rules: [rule("never negative"), rule("never negative", on: "Ride")]))
    allow("retire:\n  - { rule: \"never negative\", of: Pass, because: \"the bank counts them\" }\n")
    land("two rules, and one may go")

    save(contract(rules: [rule("never negative")]))
    commit("the rule of Ride goes")
    assert_match(/^weakening  Passes: Ride: the invariant "never negative" is gone\n#{BACKWARDS}\n  Next: .*retire: \[\{ rule: "never negative", of: Ride, because: "…" \}\]/, judged(1))

    save(contract(rules: [rule("never negative", on: "Ride")]))
    commit("the rule of Pass goes")
    said = judged(0)
    assert_match(/^weakening  Passes: Pass: the invariant "never negative" is gone\n  Allowed by pinky.yml, at line 4: retire: the rule "never negative" of Pass, because: the bank counts them$/, said)
  end

  # A new entry has to fit exactly one rule of the base commit (RFC 0016).
  def test_a_new_entry_that_fits_no_rule_or_two_is_refused
    allow("retire:\n  - { rule: \"never negative\", of: Pass, because: \"the bank counts them\" }\n")
    commit("an entry for no rule")
    assert_match(/\Apinky\.yml, line 4: main \(\h{7}\) has no rule "never negative" of Pass in Passes\.\nNext: write the sentence/, judged(2))

    save(contract(rules: [rule("never negative"), rule("never negative", kind: "postcondition")]))
    write("pinky.yml", "")
    land("two rules of Pass with one sentence")
    allow("retire:\n  - { rule: \"never negative\", of: Pass, because: \"the bank counts them\" }\n")
    commit("an entry for two rules")
    assert_match(/\Apinky\.yml, line 4: 2 rules of Pass in main \(\h{7}\) have the sentence "never negative": the invariant and the postcondition\.\nNext: give one of them another sentence/, judged(2))

    allow("retire:\n  - { rule: \"never negative\", of: Pass }\n")
    assert_match(/\Apinky\.yml, line 4: an entry under retire: has no because:\.\nNext: say why/, judged(2))
  end

  # keep: names an input of BASE, and one list: it is no permission, so its work is never done (RFC 0016).
  def test_keep_entries
    allow("tried_values:\n  - { input: use_rides.ride, keep: [9, 10], because: \"a group of 9 still comes\" }\n")
    assert_match(/\Apinky\.yml, line 4: main \(\h{7}\) has no input ride of use_rides in Passes with values that the search tried\.\nNext: write the call/, judged(2))
    allow("tried_values:\n  - { input: use_rides.rides, keep: [9], lose: [10], because: \"both\" }\n")
    assert_match(/\Apinky\.yml, line 4: an entry under tried_values: has both lose: and keep:\.\nNext: write one entry/, judged(2))
    allow("tried_values:\n  - { input: Cards.make.n, keep: [9], because: \"theirs\" }\n")
    assert_match(/\Apinky\.yml, line 4: keep: names Cards\.make, a call of another module\.\nNext: write the entry under ratchet: for the module that exposes make\./, judged(2))
    allow("tried_values:\n  - { input: use_rides.rides, keep: [] , because: \"none\" }\n")
    assert_match(/\Apinky\.yml, line 4: keep: holds .*, and no list of values\.\nNext: list them in brackets, such as keep: \[9, 10\]\./, judged(2))

    # The twin: an entry that fits, and stays.
    allow("tried_values:\n  - { input: use_rides.rides, keep: [9, 10], because: \"a group of 9 still comes\" }\n")
    land("keep 9 and 10")
    save(contract(inputs: [rides(max: 20, tried: [1, 2, 9, 10, 19, 20])]))
    commit("a widened limit")
    said = judged(0)
    refute_match(/^done /, said)
    assert_match(/^Nothing goes backwards/, said)
  end

  KEEP = "tried_values:\n  - { input: use_rides.rides, keep: [9, 10], because: \"a group of 9 still comes\" }\n"

  # A value that keep: covers, and that a call tried whole doesn't try: no more inputs help, pnk check does.
  def test_a_kept_value_that_a_call_tried_whole_does_not_try
    allow(KEEP)
    land("keep 9 and 10")
    save(contract(inputs: [rides(max: 20)]))
    commit("a wider limit, with a contract file that pnk check didn't write")
    assert_match(/^weakening  Passes: use_rides: the search no longer tries 9, 10 .*\n.*\n#{BACKWARDS}\n  Next: run pnk check, and commit what it writes: keep: gives 9, 10 back to use_rides\.rides, and the search tries every input of the call\. If they still aren't tried, the search never made the call: raise steps: or per_kind: for Passes in pinky\.yml\.$/, judged(1))

    # The twin: tried in part, where only more inputs help.
    save(contract(inputs: [rides(max: 20, given: 6)], in_part: true, most: 5))
    commit("tried in part")
    assert_match(/^  Next: raise inputs: above 5 for Passes in pinky\.yml, in a change of its own\. keep: gives 9, 10 back/, judged(1))
  end

  # A value that the limits don't allow can't be tried, kept or not: the file has to remember it.
  def test_a_forgotten_value_that_the_limits_do_not_allow
    allow(KEEP)
    land("keep 9 and 10")
    save(contract(inputs: [rides(max: 8)]))
    commit("a narrower limit, with a file that forgets 9 and 10")
    assert_match(/^weakening  Passes: use_rides: the file no longer remembers that 9, 10 was tried .*\n#{BACKWARDS}\n  Next: its limits don't allow 9, 10, so the search can't try them, and keep: doesn't help\. To remember them, take contracts\/passes\.json from main \(\h{7}\), run pnk check, and commit what it writes\. If this is meant, .*lose: \[9, 10\], because: "…" \}\]\.$/, judged(1))

    # The twin: the file that pnk check writes remembers them.
    save(contract(inputs: [rides(max: 8, tried: [1, 2, 7, 8], not_allowed: [9, 10])]))
    commit("the file as pnk check writes it")
    refute_match(/^weakening/, judged(0))
  end

  # RFC 0016: the contract file that lands has to be the one that was checked.
  def test_a_contract_file_that_is_not_committed
    save(contract(rules: [rule("a pass never has fewer than zero rides left"), rule("a pass has an owner")]))
    said = judged(1)
    assert_match(%r{^refused  contracts/passes\.json: it isn't in the current commit as it is in the folder, so what lands may not be what was checked\n  Next: commit contracts/}, said)
    assert_match(/^The ratchet fails: 1 finding of the ratchet, listed above\./, said)

    write("contracts/harbour.json", contract.with(module: "Harbour").to_s)
    assert_match(%r{^refused  contracts/harbour\.json: it isn't in the current commit}, judged(1))

    # The twin: both committed.
    commit("as checked")
    refute_match(/^refused/, judged(0))
  end

  # RFC 0016: what is remembered comes from the base commit, and not from a limit that was only tried on the way.
  def test_a_contract_file_that_remembers_what_was_only_tried_on_the_way
    save(contract(inputs: [rides(max: 2, tried: [1, 2])]))
    land("a limit of 2")
    save(contract(inputs: [rides(max: 2, tried: [1, 2], not_allowed: [9, 10])]))
    commit("10 was tried, then 2 again")
    said = judged(1)
    assert_match(%r{^refused  Passes: use_rides: its contract file remembers 9, 10 for the input rides, and main \(\h{7}\) with this check gives no value\n  Next: take contracts/passes\.json from main}, said)

    # The twin: the file of the base commit, checked again.
    save(contract(inputs: [rides(max: 2, tried: [1, 2])]))
    commit("the file of main")
    assert_match(/^No contract differs/, judged(0))
  end

  # RFC 0016: a permission works once. A limit that goes to 20, back to 10 and to 20 again can't use one lose: twice.
  def test_a_lose_used_twice
    allow(LOSE)
    land("the loss, approved")
    save(contract(inputs: [rides(max: 20)]))
    land("up to 20")

    save(contract(inputs: [rides(not_allowed: [19, 20])]))
    commit("back to 10")
    assert_match(/^refused  Passes: tried_values: lose: 9, 10 for the input use_rides.rides is in pinky.yml, at line 4, and this change takes back what it let go\n  Next: delete the entry first/, judged(1))

    # The twin: the entry is gone, in a change that is then a defining one.
    write("pinky.yml", "")
    commit("back to 10, without the entry")
    said = judged(0)
    assert_match(/^defining  the change: it is a defining change: pinky\.yml\n  Next: have a person approve it before it lands\.$/, said)
  end

  # An entry lets go what it names, and no more.
  def test_a_lose_that_names_only_some_of_the_values
    allow("tried_values:\n  - { input: use_rides.rides, lose: [10], because: \"nobody uses 10 rides\" }\n")
    land("10 may go")
    save(contract(inputs: [rides(max: 20)]))
    commit("a widened limit")
    assert_match(/^weakening  Passes: use_rides: the search no longer tries 9, 10 .*\n  This may leave .*\n#{BACKWARDS}$/, judged(1))
  end

  # RFC 0016: "lose: drops" a remembered value, in pnk check and in the list that the ratchet works out.
  def test_a_lose_that_drops_a_value_that_is_remembered
    save(contract(inputs: [rides(max: 2, tried: [1, 2], not_allowed: [9, 10])]))
    land("down to 2")
    allow(LOSE)
    save(contract(inputs: [rides(max: 2, tried: [1, 2])]))
    commit("9 and 10 are forgotten, approved")
    said = judged(0)
    assert_match(/^weakening  Passes: use_rides: the file no longer remembers that 9, 10 was tried .*\n(  This may leave .*\n)?  Allowed by pinky.yml, at line 4: tried_values: lose: 9, 10/, said)

    # The twin: without the entry, the file still has to remember them.
    write("pinky.yml", "")
    commit("9 and 10 are forgotten")
    assert_match(/^refused  Passes: use_rides: its contract file remembers no value for the input rides, and main \(\h{7}\) with this check gives 9, 10$/, judged(1))
  end

  # RFC 0016: a rule that was retired can't come back while its entry is there, nor a level that was lowered go up again.
  def test_a_retire_or_a_lower_used_twice
    sentence = "a pass never has fewer than zero rides left"
    allow("retire:\n  - { rule: \"#{sentence}\", of: Pass, because: \"the bank counts the rides\" }\n")
    land("the rule may go")
    save(contract(rules: []))
    land("the rule is gone")
    save(contract)
    commit("the rule is back")
    assert_match(/^refused  Passes: retire: the rule "#{sentence}" of Pass is in pinky.yml, at line 4, and this change takes back what it let go/, judged(1))

    git("reset", "-q", "--hard", "main")
    allow("lower:\n  - { rule: \"#{sentence}\", of: Pass, to: searched, because: \"the fare table\" }\n")
    save(contract(rules: [rule(sentence, level: "searched")]))
    land("the level is lower")
    save(contract)
    commit("the level is up again")
    assert_match(/^refused  Passes: lower: the rule "#{sentence}" of Pass to searched is in pinky.yml, at line 4, and this change takes back/, judged(1))

    # The twin: a level that goes up, with no entry for it.
    write("pinky.yml", "")
    commit("the level is up again, without the entry")
    refute_match(/^refused/, judged(0))
  end

  # RFC 0023: a new field that takes a call over inputs:, with and without the entry.
  def test_a_new_field_that_takes_a_call_over_the_limit_of_inputs
    zone = Contract::Field.new(name: "zone", type: "Integer", of: nil, min: 1, max: 3, tried: [1, 2, 3], not_allowed: nil, given: 3)
    save(contract(most: 10))
    land("at most 10 inputs")
    over = contract(inputs: [rides(given: 4), zone], in_part: true, most: 10)
    save(over)
    commit("a new field")
    assert_match(/^weakening  Passes: use_rides: none of its inputs was left out, and now some are: it has the new field zone\.\n(  This may leave .*\n)?  Next: ask for less .*\n#{BACKWARDS}\n  Next: .*search: \{ inputs: 10, because: "…" \}/, judged(1))

    git("reset", "-q", "--hard", "main")
    allow("search: { inputs: 10, because: \"a pass now has a zone\" }\n")
    land("calls may go over the limit")
    save(over)
    commit("a new field")
    assert_match(/^weakening  Passes: use_rides: none of its inputs was left out.*\n(  This may leave .*\n)?  Next: .*\n  Allowed by pinky.yml, at line 3: search: inputs: 10, because: a pass now has a zone$/, judged(0))

    # Only inputs: allows it, and only down to its number.
    ["steps: 4", "inputs: 20"].each do |bound|
      git("reset", "-q", "--hard", "main")
      allow("search: { #{bound}, because: \"another bound\" }\n")
      land("another entry")
      save(over)
      commit("a new field")
      assert_match(/^weakening  Passes: use_rides: none of its inputs was left out.*\n(  This may leave .*\n)?  Next: .*\n#{BACKWARDS}$/, judged(1))
    end
  end

  # A higher steps: that takes a call over the limit is no weakening, so it needs no entry (RFC 0023).
  def test_higher_steps_that_take_a_call_over_the_limit_need_no_entry
    pass = Contract::Field.new(name: "pass_id", type: "Pinky::Id", of: "Pass", min: nil, max: nil, tried: nil, not_allowed: nil)
    save(contract(inputs: [pass, rides], most: 4))
    land("at most 4 inputs")
    # With 6 steps, more passes exist, so the call has more inputs than 4.
    save(contract(inputs: [pass, rides(given: 4)], steps: 6, in_part: true, most: 4))
    commit("one step more")
    said = judged(0)
    assert_match(/^shown  Passes: use_rides: none of its inputs was left out, and now some are left out in some states/, said)
  end

  # RFC 0016: a search: entry works once, as lose: does.
  def test_a_search_entry_used_twice
    allow("search: { steps: 4, because: \"the fifth step takes ten minutes\" }\n")
    land("fewer steps, approved")
    save(contract(steps: 4))
    commit("four steps")
    said = judged(0)
    assert_match(/^weakening  Passes: search: steps: went from 5 to 4\n  Allowed by pinky.yml, at line 3: search: steps: 4, because: the fifth step takes ten minutes$/, said)
    land("four steps")

    # Down to 4, and no lower.
    save(contract(steps: 3))
    commit("three steps")
    assert_match(/^weakening  Passes: search: steps: went from 4 to 3\n#{BACKWARDS}$/, judged(1))

    save(contract(steps: 5))
    commit("five steps again")
    assert_match(/^refused  Passes: search: steps: 4 is in pinky.yml, at line 3, and this change takes back what it let go/, judged(1))
  end

  # RFC 0016: a level goes down to the one that lower: names, and no lower.
  def test_a_lower_level
    allow("lower:\n  - { rule: \"a pass never has fewer than zero rides left\", of: Pass, to: searched, because: \"the fare table\" }\n")
    land("a lower level, approved")
    save(contract(rules: [rule("a pass never has fewer than zero rides left", level: "runtime")]))
    commit("down to runtime")
    assert_match(/^weakening  Passes: Pass: the invariant .* was proved, and is now runtime\n(  This may leave .*\n)?#{BACKWARDS}\n  Next: .*lower: \[\{ rule: "a pass never has fewer than zero rides left", of: Pass, to: runtime/, judged(1))

    save(contract(rules: [rule("a pass never has fewer than zero rides left", level: "searched")]))
    commit("down to searched")
    assert_match(/^weakening  Passes: Pass: the invariant .* was proved, and is now searched .*\n  Allowed by pinky.yml, at line 4: lower: the rule/, judged(0))
  end

  # RFC 0016: a change can't define what is checked and implement it at once. The protected files and the approvers are the
  # base commit's.
  def test_a_change_that_mixes_defining_and_implementing
    write("pinky.yml", "defining:\n  approvers: [\"Marie, who runs the ferries\"]\n  protected: [script/land]\n")
    land("who approves")
    write("app/passes.rb", "# code\n")
    write("script/land", "# lands\n")
    said = judged(1)
    assert_match(%r{^refused  the change: it changes both what is checked \(script/land\) and the code \(app/passes\.rb\)\n  Next: split it\. First a change to script/land alone}, said)

    # A change can't take itself off the list.
    write("pinky.yml", "")
    assert_match(%r{it changes both what is checked \(pinky\.yml and script/land\) and the code \(app/passes\.rb\)}, judged(1))

    # The twins: each side alone.
    FileUtils.rm_f("#{@app}/app/passes.rb")
    assert_match(%r{^defining  the change: it is a defining change: pinky\.yml and script/land\n  Next: have it approved by Marie, who runs the ferries, as defining: in pinky\.yml says\.$}, judged(0))
    git("checkout", "-q", "main", "--", "pinky.yml")
    FileUtils.rm_f("#{@app}/script/land")
    write("app/passes.rb", "# code\n")
    write("README.md", "# either side\n")
    refute_match(/^(refused|defining)/, judged(0))
    FileUtils.rm_f("#{@app}/app/passes.rb")
    write("pinky.yml", "")
    assert_match(/^defining  the change: it is a defining change: pinky\.yml\n/, judged(0))
  end

  # #486: a new pinky.yml that Git ignores isn't in the change, and would give its permissions here only.
  def test_a_pinky_yml_that_git_ignores_is_refused
    File.write("#{@repository}/.gitignore", "pinky.yml\n")
    land("pinky.yml stays on this machine")
    allow(LOSE)
    save(contract(inputs: [rides(max: 20)]))
    commit("a widened limit")
    said = judged(2)
    assert_match(%r{\Apinky\.yml is in this folder, and Git ignores it \(\.\./\.\./\.gitignore, line 1: pinky\.yml\)\. So Git doesn't show a change to it, yet its entries under ratchet: would count here\.\nNext: take it out of what Git ignores, and commit it in a change of its own}, said)

    # The twin: once Git sees it, it is a defining change, which may use its own entry.
    FileUtils.rm_f("#{@app}/pinky.yml")
    save(contract)
    File.write("#{@repository}/.gitignore", "")
    land("Git sees pinky.yml")
    allow(LOSE)
    save(contract(inputs: [rides(max: 20)]))
    commit("a widened limit, and its loss")
    assert_match(/^defining  the change: it is a defining change: pinky\.yml\n/, judged(0))

    # Nor one that Git is told to take as unchanged.
    land("the loss, approved")
    allow(LOSE.sub("lose: [9, 10]", "lose: [9, 10, 11]"))
    write("app/passes.rb", "# code\n")
    git("update-index", "--assume-unchanged", "pinky.yml")
    assert_match(/\Apinky\.yml is in this folder, and Git is told to take it as unchanged \(assume-unchanged\)\. .*\nNext: run git update-index --no-assume-unchanged pinky\.yml, then run this again\.\n\z/, judged(2))
    git("update-index", "--no-assume-unchanged", "pinky.yml")
    assert_match(/^refused  the change: it changes both what is checked \(pinky\.yml\) and the code \(app\/passes\.rb\)/, judged(1))
  end

  # storefront, on #488: a code file that Git is told to take as unchanged is in no side of the change, so what lands isn't what was judged.
  # Its twin, once Git sees the file again, is judged as a change of code.
  def test_a_code_file_that_git_takes_as_unchanged_is_refused
    write("app/passes.rb", "# code\n")
    land("the code")
    write("app/passes.rb", "# other code\n")
    write("lib/fares.rb", "# more code\n")
    git("add", "lib/fares.rb")
    git("update-index", "--assume-unchanged", "app/passes.rb")
    git("update-index", "--skip-worktree", "lib/fares.rb")
    assert_equal "Git is told to take app/passes.rb, lib/fares.rb as unchanged (assume-unchanged, skip-worktree). So a change to them isn't seen, and the ratchet would judge another change " \
                 "than the one here.\nNext: run git update-index --no-assume-unchanged app/passes.rb and git update-index --no-skip-worktree lib/fares.rb, then run this again.\n", judged(2)
    git("update-index", "--no-assume-unchanged", "app/passes.rb")
    git("update-index", "--no-skip-worktree", "lib/fares.rb")
    refute_match(/^refused/, judged(0))
  end

  # #184: the rows of a spec, as pnk diff reads them from contracts/ and the spec from the folder. A row that was done and is open goes
  # backwards, and so do rows compared with another text of the spec. The twin is the base itself. ratchet_spec_test.rb has the rest.
  def test_the_rows_of_a_spec
    text = "---- MODULE Passes ----\n====\n"
    write("spec/Passes.tla", text)
    rows = ->(status) { [Contract::Row.new(group: "action", name: "UseRides", status:, level: ("proved" if status == "done"))] }
    spec = ->(status, sha = Digest::SHA256.hexdigest(text)) do
      Contract::Spec.new(path: "spec/Passes.tla", files: [Contract::Fingerprint.new(name: "Passes.tla", sha256: sha)], rows: rows.call(status), outside: [], not_compared: [])
    end
    save(contract.with(spec: spec.call("done")))
    land("the spec, and its rows")
    refute_match(/^(weakening|refused)/, judged(0))

    save(contract.with(spec: spec.call("open")))
    assert_match(/^weakening  Passes: action UseRides: it was done, proved, and is now open\n#{BACKWARDS}\n  Next: make the code do what action UseRides of spec\/Passes\.tla says again/, judged(1))
    save(contract.with(spec: spec.call("done", "b" * 64)))
    assert_match(%r{^refused  spec/Passes\.tla: contracts/passes\.json has rows that were compared with another text of Passes\.tla than there is now$}, judged(1))
  end

  # #486: what the change is reaches outside the app's folder, where its CI and code that it loads can be.
  def test_a_change_outside_the_folder_is_on_a_side_too
    allow(LOSE)
    FileUtils.mkdir_p("#{@repository}/lib")
    File.write("#{@repository}/lib/fares.rb", "# loaded by the app\n")
    said = judged(1)
    assert_match(%r{^refused  the change: it changes both what is checked \(pinky\.yml\) and the code \(\.\./\.\./lib/fares\.rb\)}, said)

    FileUtils.rm_rf("#{@repository}/lib")
    FileUtils.mkdir_p("#{@repository}/.github/workflows")
    File.write("#{@repository}/.github/workflows/check.yml", "# runs the checks\n")
    write("app/passes.rb", "# code\n")
    assert_match(%r{^refused  the change: it changes both what is checked \(\.\./\.\./\.github/workflows/check\.yml and pinky\.yml\) and the code \(app/passes\.rb\)}, judged(1))

    # The twins: a Markdown file outside is on either side, and the same change inside the folder is seen as before.
    FileUtils.rm_rf("#{@repository}/.github")
    FileUtils.rm_f("#{@app}/app/passes.rb")
    File.write("#{@repository}/NOTES.md", "# either side\n")
    assert_match(/^defining  the change: it is a defining change: pinky\.yml\n/, judged(0))
  end

  # What was added in BASE would read as gone.
  def test_a_base_with_commits_that_this_one_lacks
    git("switch", "-q", "main")
    write("note", "a")
    commit("more on main")
    git("switch", "-q", "work")
    assert_match(/\Amain \(\h{7}\) has commits that the current one doesn't have, .*\nNext: merge main \(\h{7}\) into this branch first/, judged(2))
  end

  # A program reads the same as a person.
  def test_json
    save(contract(inputs: [rides(max: 20)]))
    commit("a widened limit")
    out, _, code = ratchet("--json")
    assert_equal 1, code
    found = JSON.parse(out)
    lost = found.fetch("changes").find { |change| change["kind"] == "weakening" }
    assert_equal [true, nil], lost.values_at("backwards", "allowed_by")
    assert_match(/lose: \[9, 10\]/, lost.fetch("ratchet_next"))
    assert_equal({ "findings" => [] }, found.fetch("ratchet"))
    assert_nil JSON.parse(Open3.capture3(GIT, *PNK, "diff", "main", "--json", chdir: @app).first).fetch("ratchet")
  end
end
