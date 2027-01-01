# frozen_string_literal: true

require "minitest/autorun"
require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky-cli"

# `pnk diff BASE` (#29; RFC 0008, "Comparing two contracts"), as a person and as a script see it. How each change is judged
# is in contract_comparison_test.rb.
class DiffTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "#{ROOT}/pinky-cli/exe/pnk"].freeze
  Contract = Pinky::Internal::Contract
  PASSES = "contracts/passes.json"
  # Nothing of the person's own settings, and no maintenance: Git leaves it running after a commit or a fetch, and it removed
  # its lock while teardown removed the folder.
  GIT = { "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_SYSTEM" => File::NULL,
          "GIT_CONFIG_COUNT" => "2", "GIT_CONFIG_KEY_0" => "maintenance.auto", "GIT_CONFIG_VALUE_0" => "false", "GIT_CONFIG_KEY_1" => "gc.auto", "GIT_CONFIG_VALUE_1" => "0", "GIT_AUTHOR_NAME" => "t", "GIT_AUTHOR_EMAIL" => "t@example.com",
          "GIT_COMMITTER_NAME" => "t", "GIT_COMMITTER_EMAIL" => "t@example.com" }.freeze
  WRITTEN = "This compares contract files, which only a pnk check that passes writes. If the code has changed since, run pnk check first, then this again."

  # An app in a folder of its repository. pnk diff never loads it, so app.rb would fail.
  def setup
    @repository = File.realpath(Dir.mktmpdir("pnk-diff"))
    @app = "#{@repository}/apps/ferry"
    write("app.rb", "raise 'pnk diff loaded the app'\n")
    git("init", "-q", "-b", "main", at: @repository)
    commit("no contracts")
    save(contract)
    commit("contracts")
  end

  def teardown = FileUtils.remove_entry(@repository)

  def git(*arguments, at: @app)
    out, status = Open3.capture2e(GIT, "git", "-C", at, *arguments)
    assert status.success?, out
    out
  end

  def commit(message)
    git("add", "-A", at: @repository)
    git("commit", "-q", "-m", message)
  end

  def write(file, text)
    FileUtils.mkdir_p(File.dirname("#{@app}/#{file}"))
    File.write("#{@app}/#{file}", text)
  end

  # Not `diff`, which Minitest calls to show a failed assert_equal.
  def pnk_diff(*arguments, at: @app, env: {})
    out, err, status = Open3.capture3({ **GIT, **env }, *PNK, "diff", *arguments, chdir: at)
    [out, err, status.exitstatus]
  end

  def says(expected, words, *arguments, **)
    out, err, code = pnk_diff(*arguments, **)
    assert_equal expected, code, out + err
    assert_match(words, expected == 2 ? err : out)
    assert_empty expected == 2 ? out : err
    assert_match(/^Next: /, err) if expected == 2
    out + err
  end

  def field(name, **more) = Contract::Field.new(name:, type: "Integer", of: nil, min: nil, max: nil, tried: nil, not_allowed: nil).with(**more)
  def rule(sentence, level: "proved") = Contract::Rule.new(on: "Pass", kind: "invariant", sentence:, level:, refusal: nil, accept: nil, because: nil)

  # As a check writes it: a value that a raised limit no longer allows is remembered.
  def contract(name: "Passes", inputs: %w[rides], min: 1, constants: {}, rules: [rule("a")], tried: [min, min + 1])
    call = Contract::Call.new(name: "use_rides", kind: "operation", to: "everyone", inputs: inputs.map { |input| field(input, min:, tried:, not_allowed: ([*1...min] if min > 1)) }, answers: [], guards: [],
                              refusals: ["invalid_input"], parts: nil, answered: nil)
    search = Contract::Search.new(steps: 5, per_kind: 2, states: 200_000, values: "field_limits_and_samples", exhausted: true, steps_covered: 5)
    Contract.new(format: 1, module: name, calls: [call], rules:, search:, constants: constants.map { |known, value| Contract::Constant.new(name: known, value:) },
                 aggregates: [], events: [])
  end

  def save(contract) = write("contracts/#{contract.module.downcase}.json", contract.to_s)

  # "No difference" alone would say that the code breaks nothing.
  def test_no_difference_says_what_was_compared
    said = says(0, /^No contract differs from main \(\h{7}\)\. #{WRITTEN}\n\z/, "main")

    assert_includes said, Contract::Comparison::GAP
    refute_match(/^(breaking|weakening|Next)/, said)
  end

  # Committed or not.
  def test_what_breaks_or_claims_less_comes_first_in_the_whole_app
    save(contract(name: "Aboard"))
    commit("two modules")
    save(contract(name: "Aboard", constants: { "MOST" => "9" }, rules: []))
    save(contract(min: 2))
    said = says(1, /^Found 1 breaking change and 1 weakening, listed first\. #{WRITTEN}\nNext: make sure that every caller .* and that each weakening is meant\. .*\n\z/, "main")

    assert_match(/\ACompared contracts\/ with main \(\h{7}\)\.\n\nbreaking  Passes: .*\n\nweakening  Aboard: .*\n\nshown  Aboard: .*\n\ncompatible  Passes: .*\n\nSome changes don't show/, said)
    assert_includes said, Contract::Comparison::GAP
  end

  def test_what_is_only_shown_gives_exit_code_0
    save(contract(constants: { "MOST" => "9" }))
    says(0, /^Nothing is breaking or weaker, in 1 change, listed above\. #{WRITTEN}\n\z/, "main")
  end

  # Between what claims less and what is shown, with its own Next:, also of the change after it (chirp, on #322).
  def test_what_is_not_judged_gives_exit_code_0_and_each_change_has_its_own_next_step
    save(flow(%w[Look Tax]))
    commit("a flow")
    save(flow(%w[Tax Look]).with(constants: [Contract::Constant.new(name: "MOST", value: "9")]))
    said = says(0, /^Nothing is breaking or weaker, in \d changes/, "main")
    assert_match(/\ACompared .*\n\nnot judged  Shop: checkout: its parts were .*\n\n(shown  Shop: .*\n)+\nSome changes/, said)

    save(flow(%w[Look Tax], price: 1, rate: 2))
    commit("a source")
    save(flow(%w[Look Tax New], price: 3, rate: 1))
    said = says(1, /^Found 2 breaking changes/, "main")
    assert_match(/^breaking  .* takes price .*\n  Next: if Shop::Look still answers price, to keep .* New, price: :another_name\..*\nbreaking  .* takes rate .*\n  Next: make sure that every caller still means/, said)
  end

  # `price` and `rate` are the places of the parts that Place takes them from.
  def flow(operations, price: nil, rate: nil)
    taken = { "price" => price, "rate" => rate }.compact.map { |name, part| Contract::Taken.new(name:, from: "Shop::#{operations[part - 1]}", part:, answer: name) }
    parts = [*operations.map { |name| ["Shop::#{name}", []] }, ["Shop::Place", taken]].map { |operation, takes| Contract::Part.new(operation:, takes:, refusals: []) }
    call = Contract::Call.new(name: "checkout", kind: "flow", to: "everyone", inputs: [], answers: [], guards: [], refusals: ["invalid_input"], parts:, answered: [])
    contract(name: "Shop", rules: []).with(calls: [call])
  end

  # What --json prints: one document, all of standard output, with the exit code in it.
  def document(expected, *arguments, **)
    out, err, code = pnk_diff(*arguments, **)
    assert_equal expected, code, out + err
    assert_equal 1, out.lines.size, out
    refute_match(/Next: /, out)
    assert_empty err unless expected == 2
    found = JSON.parse(out)
    assert_equal [1, "diff", code], found.values_at("format", "command", "exit_code")
    [found, err]
  end

  # RFC 0008, "The command line". The report names three rules, and a program gets all of them.
  def test_a_document_has_each_change_with_all_its_rules_and_its_next_step
    base = git("rev-parse", "HEAD").strip
    [%w[main --json], %w[--json main]].each do |arguments|
      found, = document(0, *arguments)
      assert_equal ["main", base, nil, nil, nil, []], found.values_at("base", "commit", "error", "next", "moved_on", "changes")
      assert_equal [Contract::Comparison::GAP, WRITTEN], found.values_at("not_shown", "compares")
    end

    guard = Contract::Guard.new(operation: "Passes::UseRides", sentence: "enough", refusal: "not_enough", statuses: nil)
    rules = %w[a b c d].map { |sentence| rule(sentence).with(refusal: "not_enough") }
    guarded = contract(rules:).then { |one| one.with(calls: [one.calls[0].with(guards: [guard], refusals: %w[invalid_input not_enough])]) }
    save(guarded)
    commit("a guard")
    save(contract(rules:, constants: { "MOST" => "9" }, min: 2))
    found, = document(1, "main", "--json")
    kinds = found["changes"].map { |change| change["kind"] }
    assert_equal kinds.sort_by { |kind| %w[breaking weakening not_judged shown compatible].index(kind) }, kinds
    assert_includes kinds, "breaking"
    assert_equal "make sure that every caller can take what is breaking. Say why in the pull request, or change the code back.", found["next"].sub(" and that each weakening is meant", "")
    gone = found["changes"].find { |change| change["related"].any? }
    assert_equal(%w[a b c d].map { |sentence| { "module" => "Passes", "on" => "Passes::Pass", "kind" => "invariant", "sentence" => sentence } }, gone["related"])
    assert_equal ["Passes", "Passes: use_rides"], found["changes"].find { |change| change["message"].include?("had min: 1") }.values_at("module", "where")
  end

  # The order of the report: what breaks comes first, also when a module before it has only something to show.
  def test_a_document_has_what_breaks_first_whichever_module_it_is_in
    save(contract(name: "Aboard"))
    commit("two modules")
    save(contract(name: "Aboard", constants: { "MOST" => "9" }))
    save(contract(min: 2))
    found, = document(1, "main", "--json")

    assert_equal [%w[breaking Passes], %w[shown Aboard]], found["changes"].map { |change| change.values_at("kind", "module") }.first(2)
  end

  def test_a_document_has_the_next_step_of_a_change_and_no_document_has_it_in_its_message
    save(flow(%w[Look Tax], price: 1, rate: 2))
    commit("a source")
    save(flow(%w[Look Tax New], price: 3, rate: 1))
    found, = document(1, "main", "--json")
    price, rate = %w[price rate].map { |name| found["changes"].find { |change| change["message"].include?("takes #{name} ") } }

    assert_match(/\Aif Shop::Look still answers price, .*:another_name\./, price["next"])
    assert_match(/\Amake sure that every caller still means/, rate["next"])
    assert_nil found["changes"].find { |change| change["kind"] == "not_judged" }["next"]
  end

  def test_a_document_says_when_the_base_moved_on
    shared = git("rev-parse", "HEAD").strip
    git("checkout", "-q", "-b", "mine")
    git("checkout", "-q", "main")
    git("commit", "-q", "--allow-empty", "-m", "more")
    git("checkout", "-q", "mine")
    moved = document(0, "main", "--json").first["moved_on"]
    assert_equal shared, moved["shared"]
    assert_match(/\Amain has commits that the current one doesn't have\./, moved["message"])
    assert_match(/run bundle exec pnk diff \$\(git merge-base main HEAD\)\z/, moved["next"])

    git("checkout", "-q", "--orphan", "alone")
    git("commit", "-q", "-m", "alone")
    moved = document(0, "main", "--json").first["moved_on"]
    assert_nil moved["shared"]
    assert_match(/have no commit in common/, moved["message"])
  end

  # The words are on standard error too, as without --json.
  def test_no_answer_is_a_document_too
    [[%w[--json], "pnk diff takes one commit to compare with."], [%w[main --json --json], "pnk diff takes one commit to compare with."],
     [%w[nope --json], "Git knows no commit nope here."], [%w[main --ratchet --ratchet --json], "pnk diff takes --ratchet once."]].each do |arguments, words|
      found, err = document(2, *arguments)
      assert_equal words, found["error"]
      refute_nil found["next"]
      assert_equal "#{words}\nNext: #{found["next"]}\n", err
    end
  end

  # RFC 0023. The commit has a file of format 1, which says nothing of inputs that were left out.
  def test_a_call_that_is_tried_in_part_against_a_file_of_format_1_and_then_of_format_2
    assert_equal 1, JSON.parse(File.read("#{@app}/#{PASSES}"))["format"]
    save(in_part([1, 2, 3]))
    said = says(1, /^Found 1 weakening, listed first\./, "main")
    assert_match(/^weakening  Passes: use_rides: none of its inputs was left out, and now some are: rides was given 2 values, and is now given 3\.\n(  This may .*\n)?  Next: ask for less in this call, or raise inputs: in pinky\.yml\.$/, said)

    commit("in part")
    save(in_part([1, 2, 3, 4]))
    said = says(0, /^Nothing is breaking or weaker/, "main")
    assert_match(/^shown  Passes: use_rides: it is tried in part, .*\.\n  The inputs tried before .*\n  Next: if a search found a run/, said)
  end

  def in_part(tried)
    whole = contract(tried:)
    call = whole.calls[0]
    whole.with(format: 2, calls: [call.with(in_part: true, inputs: call.inputs.map { |input| input.with(given: tried.size) })], search: whole.search.with(inputs: 1, exhausted: false))
  end

  # The example of RFC 0022.
  def test_the_constants_of_rfc_0022
    save(contract(constants: { "MOST_GROUP_RIDES" => "1000", "MOST_RIDES" => "100" }))
    commit("constants")
    save(contract(constants: { "MOST_GROUP_RIDES" => "1200", "MOST_RIDES" => "120" }))

    assert_includes says(0, /shown/, "main"), <<~TEXT
      shown  Passes: the constant MOST_GROUP_RIDES was 1000, and is now 1200
      shown  Passes: the constant MOST_RIDES was 100, and is now 120
    TEXT
  end

  # storefront counted one raised limit with 73 rules for each value.
  def test_the_rules_that_a_change_may_leave_weaker_are_named_once_and_counted
    rules = ("a".."f").map { |sentence| rule(sentence) }
    save(contract(rules:))
    save(contract(name: "Aboard", rules:))
    commit("rules")
    save(contract(rules: rules.first(2), tried: [1]))
    said = says(1, /^weakening  Passes: use_rides: the search no longer tries 2 for the input rides, which its limits allow$/, "main")
    assert_includes said, "\n  This may leave 6 rules weaker: \"a\" of Passes::Pass, \"b\" of Passes::Pass, \"c\" of Passes::Pass and 3 more.\n"

    # Two changes with the same rules.
    both = { rules:, inputs: %w[rides bikes] }
    save(contract(**both))
    commit("two inputs")
    save(contract(**both, tried: [1]))
    said = says(1, /^weakening  .* rides, .*\nweakening  .* bikes, .*\n  These 2 changes may leave 6 rules weaker: /, "main")
    assert_equal 1, said.scan("weaker: ").size
  end

  def test_what_names_a_commit
    git("tag", "v1")
    git("branch", "feature/limits")
    save(contract(min: 2))
    commit("breaks")
    sha = git("rev-parse", "HEAD~1").strip

    ["v1", "feature/limits", "HEAD~1", sha, sha[0, 9]].each { |base| says(1, /^breaking  Passes: use_rides/, base) }
    says(1, /\ACompared contracts\/ with #{sha[0, 7]}\.$/, sha)
    says(0, /\ACompared contracts\/ with HEAD \(\h{7}\)\.$/, "HEAD")
  end

  # What starts with - would be an option: --output writes a file.
  def test_what_names_no_commit
    says(2, /\AHEAD:apps is a tree in this repository, and no commit\.$/, "HEAD:apps")
    says(2, /\AHEAD:apps\/ferry\/app\.rb is a blob /, "HEAD:apps/ferry/app.rb")
    ["nope", "^main", "main\nx", "main~9"].each { |base| says(2, /\AGit knows no commit /, base) }
    ["main..HEAD", "main...HEAD", "main..", "..main", "main@{0}..HEAD", "main@{0}...HEAD@{0}"].each { |base| says(2, /\A#{Regexp.escape(base)} is a range, and no commit\.\nNext: give one commit/, base) }
    # Two dots in a text to look for.
    write("note", "a")
    commit("one..two")
    ["HEAD^{/one..two}", "main@{0}^{/one..two}"].each { |base| says(0, /^No contract differs/, base) }
    ["--output=#{@app}/written", "-h", "--all", "", "--"].each { |base| says(2, /\Apnk diff takes one commit to compare with\.$/, base) }
    [[], %w[main main]].each { |arguments| says(2, /\Apnk diff takes one commit/, *arguments) }
    says(2, /\Apnk diff takes --ratchet once\.$/, "main", "--ratchet", "--ratchet")
    says(2, /\Apnk diff takes one commit/, "--ratchet")
    refute_path_exists "#{@app}/written"
  end

  def test_a_base_that_moved_on_is_said_first_and_its_command_works_when_pasted
    git("switch", "-q", "-c", "it's-mine")
    git("switch", "-q", "main")
    git("branch", "-m", "main", "ma$in")
    save(contract(name: "Gained"))
    commit("main moves on")
    git("switch", "-q", "it's-mine")
    said = says(1, /^breaking  Gained: use_rides: it is no longer exposed$/, "ma$in")
    assert_match(/\A.*\n\nma\$in has commits that the current one doesn't have\. What they added reads as gone here/, said)

    # In a shell, with pnk in the place of bundle exec pnk.
    command = said[/run bundle exec (pnk diff .*)$/, 1].sub("pnk", PNK.map { |word| "'#{word}'" }.join(" "))
    out, status = Open3.capture2e(GIT, "sh", "-c", command, chdir: @app)
    assert_equal 0, status.exitstatus, out
    assert_match(/^No contract differs from \h{7}\./, out)
    refute_match(/has commits/, out)
  end

  def test_two_histories_with_nothing_in_common
    git("switch", "-q", "--orphan", "other")
    write("app.rb", "")
    save(contract)
    commit("another start")

    assert_match(/^main and the current commit have no commit in common in this clone/, says(0, /No contract differs/, "main"))
  end

  def test_no_contracts_on_one_side_is_no_answer
    says(2, /\AThere is no contract in main~1 \(\h{7}\), .*\nNext: if this app has just started with contracts, commit contracts\/\. The comparison works from that commit on\./, "main~1")
    FileUtils.rm_r("#{@app}/contracts")
    says(2, /\AThere is no contract in contracts\/ in this folder, .*\nNext: run pnk check/, "main")
  end

  def test_a_module_on_one_side_only
    save(contract(name: "Aboard"))
    says(0, /^compatible  Aboard: use_rides: it is new/, "main")
    FileUtils.rm("#{@app}/#{PASSES}")
    says(1, /^breaking  Passes: use_rides: it is no longer exposed$/, "main")
  end

  # Never "no difference" (RFC 0009).
  def test_a_file_that_cannot_be_read_is_no_answer_on_either_side
    whole = contract.to_s
    { "{}" => /isn't a contract that Pinky wrote/, whole.sub('"format": 1', '"format": 99') => /has the format 99/, "<<<<<<< HEAD\n#{whole}" => /marks of a merge conflict/ }.each do |text, words|
      write(PASSES, text)
      assert_match(/That is in contracts\/ in this folder\.$/, says(2, words, "main"))
      commit("broken")
      write(PASSES, whole)
      assert_match(/That is in contracts\/ in main \(\h{7}\)\.\nNext: compare with another commit\./, says(2, words, "main"))
      commit("whole")
    end
  end

  # What is behind a link isn't in the commit.
  def test_a_link_is_no_contract
    FileUtils.mv("#{@app}/#{PASSES}", "#{@app}/elsewhere.json")
    File.symlink("../elsewhere.json", "#{@app}/#{PASSES}")
    behind = "contracts/passes\\.json is a link or another repository, and what is behind it isn't read"
    says(2, /\A#{behind}\. That is in contracts\/ in this folder\.$/, "main")
    commit("a linked file")
    FileUtils.rm("#{@app}/#{PASSES}")
    save(contract)
    says(2, /\A#{behind}\. That is in contracts\/ in main/, "main")

    FileUtils.mv("#{@app}/contracts", "#{@app}/others")
    File.symlink("others", "#{@app}/contracts")
    says(2, /\Acontracts is a link or another repository.*in this folder\.$/, "main")
    commit("a linked folder")
    FileUtils.rm("#{@app}/contracts")
    save(contract)
    says(2, /\Acontracts is a link or another repository.*in main/, "main")

    # Another repository in the place of a file, whose text isn't in this one.
    git("rm", "-q", "-r", "--cached", "contracts")
    git("update-index", "--add", "--cacheinfo", "160000,#{git("rev-parse", "HEAD").strip},apps/ferry/#{PASSES}")
    git("commit", "-q", "-m", "a submodule")
    says(2, /\A#{behind}.*in main/, "main")
  end

  # printfarm, on #322: the module behind it read as new, or as gone.
  def test_a_linked_folder_inside_contracts_is_no_answer_on_either_side
    write("contracts/harbour/passes.json", contract(name: "Harbour::Passes").to_s)
    commit("nested")
    FileUtils.mv("#{@app}/contracts/harbour", "#{@app}/elsewhere")
    File.symlink("../elsewhere", "#{@app}/contracts/harbour")
    says(2, %r{\Acontracts/harbour is a link .* in this folder\.\nNext: put the files there}, "main")
    commit("linked")
    File.delete("#{@app}/contracts/harbour")
    write("contracts/harbour/passes.json", contract(name: "Harbour::Passes", min: 2).to_s)
    says(2, %r{\Acontracts/harbour is a link .* in main \(\h{7}\)\.\nNext: compare with another commit}, "main")
    says(1, /^breaking  Harbour::Passes: use_rides: the input rides had min: 1/, "main~1")
  end

  # printfarm, on #322: the module in it read as gone, or wasn't mentioned. root can read every folder, so for root the two are
  # compared.
  def test_a_folder_that_cannot_be_read_is_no_answer
    write("contracts/harbour/passes.json", contract(name: "Harbour::Passes").to_s)
    closed("contracts/harbour", 0o000, 0o444, 0o111) # A module that is new here.
    commit("nested")
    closed("contracts/harbour", 0o000, 0o444, 0o111)
    closed("contracts", 0o000, 0o444, 0o111)
    says(0, /^No contract differs/, "main")
  end

  def closed(folder, *modes)
    modes.each do |mode|
      File.chmod(mode, "#{@app}/#{folder}")
      next says(0, /^compatible  Harbour|^No contract differs/, "main") if Process.uid.zero?

      says(2, /\AThe folder #{folder} can't be read, so what is in it can't be compared\.\nNext: give yourself the right/, "main")
    ensure
      File.chmod(0o755, "#{@app}/#{folder}")
    end
  end

  # printfarm, on #322: Git picks one, and only warns.
  def test_a_name_of_two_things_is_no_answer
    save(contract(min: 2))
    git("branch", "same")
    commit("breaks")
    git("tag", "same")
    sha = git("rev-parse", "HEAD~1").strip
    git("branch", sha[0, 7])
    git("update-ref", "refs/remotes/origin/main", sha)
    git("branch", "origin/main")

    ["same", "same~0"].each { |base| says(2, %r{\Asame names more than one thing in this repository: refs/heads/same, refs/tags/same\.\nNext: write the one you mean in full, such as pnk diff refs/heads/same#{base.delete_prefix("same")}\.$}, base) }
    says(2, %r{\Aorigin/main names more than one thing in this repository: refs/heads/origin/main, refs/remotes/origin/main\.$}, "origin/main")
    says(2, %r{\A#{sha[0, 7]} names more than one thing in this repository: refs/heads/#{sha[0, 7]}, #{sha}\.$}, sha[0, 7])
    git("config", "core.warnAmbiguousRefs", "false")
    says(2, /\Asame names more than one thing/, "same")
    says(2, /\Asame\.\.HEAD is a range, and no commit\.$/, "same..HEAD")
    # A tag called HEAD, as on macOS a branch called head: @ has no name to list beside it (chirp).
    git("update-ref", "refs/tags/HEAD", sha)
    said = says(2, /\A@ may name more than one thing in this repository\. Git says: refname '.*' is ambiguous\.$/, "@")
    git("update-ref", "-d", "refs/tags/HEAD")
    says(0, /^No contract differs|^Nothing is breaking/, said[/such as pnk diff (\h+), which/, 1])
    # What it says to write.
    ["refs/heads/same", "refs/remotes/origin/main", sha].each { |base| says(1, /^breaking/, base) }
    says(0, /^No contract differs/, "refs/tags/same")
  end

  # printfarm, on #322: Git takes another folder for the top, where another app has its contracts.
  def test_a_repository_that_is_somewhere_else_by_its_settings_is_no_answer
    FileUtils.mkdir_p("#{@repository}/contracts")
    File.write("#{@repository}/#{PASSES}", contract(min: 7).to_s)
    commit("another app at the top")
    wrong = /\AGit finds a repository around this folder, but doesn't take the folder for a part of it\.\nNext: look at core\.bare and core\.worktree/
    git("config", "core.bare", "true")
    says(2, wrong, "main")
    git("config", "core.bare", "false")
    [@app, "#{@repository}/apps", File.dirname(@repository), Dir.tmpdir].each do |top|
      git("config", "core.worktree", top)
      says(2, wrong, "main")
    end
    git("config", "--unset", "core.worktree")
    says(0, /^No contract differs/, "main")

    # A worktree of a bare clone, and a submodule, which has core.worktree set, are right.
    Dir.mktmpdir do |folder|
      git("clone", "-q", "--bare", @repository, "#{folder}/bare")
      git("worktree", "add", "-q", "#{folder}/tree", "main", at: "#{folder}/bare")
      says(0, /^No contract differs/, "main", at: "#{folder}/tree/apps/ferry")
      git("init", "-q", "#{folder}/outer")
      git("-c", "protocol.file.allow=always", "submodule", "add", "-q", @repository, "inner", at: "#{folder}/outer")
      says(0, /^No contract differs/, "main", at: "#{folder}/outer/inner/apps/ferry")
    end
  end

  # printfarm, on #322: it read as no longer exposed.
  def test_a_contract_that_a_sparse_checkout_leaves_out_is_no_answer
    save(contract(name: "Aboard"))
    commit("two modules")
    git("sparse-checkout", "set", "--no-cone", "/*", "!/apps/ferry/contracts/aboard.json", at: @repository)
    refute_path_exists "#{@app}/contracts/aboard.json"
    says(2, %r{\AA sparse checkout leaves contracts/aboard\.json out of this folder, .*\nNext: take contracts/ into the checkout}, "main")
    git("sparse-checkout", "disable", at: @repository)
    says(0, /^No contract differs/, "main")
    # What is no contract doesn't matter.
    write("contracts/README.md", "ours")
    commit("a note")
    git("sparse-checkout", "set", "--no-cone", "/*", "!/apps/ferry/contracts/README.md", at: @repository)
    says(0, /^No contract differs/, "main")
    # One that a person removed is gone.
    FileUtils.rm("#{@app}/contracts/aboard.json")
    says(1, /^breaking  Aboard: use_rides: it is no longer exposed/, "main")
  end

  def test_it_needs_an_app_a_repository_and_git
    says(2, /\AThere is no app\.rb in this folder\.$/, "main", at: @repository)
    says(2, /\Apnk diff needs Git, which isn't installed/, "main", env: { "PATH" => "#{@app}/nothing" })
    Dir.mktmpdir do |folder|
      FileUtils.cp_r("#{@app}/.", folder)
      says(2, /\AGit finds no repository here: not a git repository/, "main", at: folder, env: { "GIT_CEILING_DIRECTORIES" => File.dirname(File.realpath(folder)) })
    end
  end

  # Git sets GIT_DIR for a hook in a worktree, and then takes the current folder for the top of the repository, where another
  # app has its contracts (the maintainer, on #322).
  def test_a_hook_in_a_worktree_reads_the_contracts_of_this_app
    other = "#{@repository}/#{PASSES}"
    FileUtils.mkdir_p(File.dirname(other))
    File.write(other, contract(min: 7).to_s)
    commit("another app at the top")
    hook = "#{@repository}/.git/hooks/pre-commit"
    FileUtils.mkdir_p(File.dirname(hook))
    File.write(hook, "#!/bin/sh\necho \"GIT_DIR is $GIT_DIR\"\ncd apps/ferry\n#{PNK.map { |word| "'#{word}'" }.join(" ")} diff main\n")
    File.chmod(0o755, hook)
    Dir.mktmpdir do |folder|
      git("worktree", "add", "-q", "-b", "work", "#{folder}/tree")
      said = git("commit", "--allow-empty", "-m", "nothing", at: "#{folder}/tree")
      assert_match(%r{^GIT_DIR is /.*/worktrees/tree$}, said)
      assert_match(/^No contract differs from main/, said)

      File.write("#{folder}/tree/apps/ferry/#{PASSES}", contract(min: 2).to_s)
      _, err, = Open3.capture3(GIT, "git", "-C", "#{folder}/tree", "commit", "--allow-empty", "-m", "breaks")
      assert_match(/^breaking  Passes: use_rides: the input rides had min: 1, and now has min: 2$/, err)
    end
  end

  # Set by a person, with no repository around the app: no answer, and never another folder's contracts.
  def test_git_dir_set_on_purpose
    save(contract(min: 2))
    says(1, /^breaking/, "main", env: { "GIT_DIR" => "#{@repository}/.git" })
    says(1, /^breaking/, "main", env: { "GIT_DIR" => "/nowhere", "GIT_WORK_TREE" => "/", "GIT_INDEX_FILE" => "/nowhere" })
    Dir.mktmpdir do |folder|
      FileUtils.cp_r("#{@app}/.", folder)
      env = { "GIT_DIR" => "#{@repository}/.git", "GIT_CEILING_DIRECTORIES" => File.dirname(File.realpath(folder)) }
      says(2, /\AGit finds no repository here: .*\nNext: .* GIT_DIR isn't used here: the repository has to be around the app\.$/, "main", at: folder, env:)
    end
  end

  # As in CI.
  def test_a_clone_without_the_whole_history_says_to_fetch_it
    save(contract(min: 2))
    commit("breaks")
    Dir.mktmpdir do |folder|
      git("clone", "-q", "--depth", "1", "file://#{@repository}", "#{folder}/clone")
      app = "#{folder}/clone/apps/ferry"
      says(2, /\AGit knows no commit HEAD~1 here, and this clone doesn't have the whole history\.\nNext: fetch it, for example with git fetch --unshallow/, "HEAD~1", at: app)
      git("fetch", "-q", "--unshallow", at: app)
      says(1, /^breaking/, "HEAD~1", at: app)
    end
  end

  def test_it_writes_nothing_and_fetches_nothing
    save(contract(min: 2))
    state = -> { Dir.glob("#{@repository}/**/*", File::FNM_DOTMATCH).sort.select { |file| File.file?(file) }.to_h { |file| [file, [File.mtime(file), Digest::SHA256.file(file)]] } }
    before = state.call
    says(1, /^breaking/, "main")
    assert_equal before, state.call

    # A clone that left the files out has them fetched by whoever reads them.
    git("config", "uploadpack.allowFilter", "true")
    Dir.mktmpdir do |folder|
      git("clone", "-q", "--no-checkout", "--filter=blob:none", "file://#{@repository}", "#{folder}/clone")
      app = "#{folder}/clone/apps/ferry"
      FileUtils.mkdir_p(File.dirname(app))
      FileUtils.cp_r(@app, app)
      said = says(2, /\AGit can't read main \(\h{7}\): .*\nNext: fetch what this clone doesn't have of it, for example with git fetch --refetch --no-filter, then/, "main", at: app)
      # What it says to do.
      git(*said[/with git (fetch .*?), then/, 1].split, at: app)
      says(1, /^breaking/, "main", at: app)
    end
  end
end
