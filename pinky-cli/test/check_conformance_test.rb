# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "digest"
require "pinky-cli"
require_relative "../../pinky-core/test/support/plain_ruby"
require_relative "../../pinky-tla/test/support/recorded_java"

# The progress report of pnk check, and --strict (RFC 0016, "The progress report" and "Which command fails, and when", #183), run as a
# person does in a copy of the ferry company's app: pnk export tla, pnk spec, then pnk check. Here every guard of the app protects a rule,
# and its flows have no postcondition, which Pinky can't compare yet (#182). So the app's own check passes, and every row can be done.
class CheckConformanceTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = "#{ROOT}/pinky-cli/exe/pnk"
  LIBRARIES = %w[core cli tla].map { |name| "-I#{ROOT}/pinky-#{name}/lib" }.freeze
  # A release, whose version stands for its revision: without it, a checkout with a change never has a saved result that counts.
  RELEASED = "-r#{ROOT}/pinky-cli/test/support/released.rb"
  # The rows that a NotFollowed keeps open below: a guard, an effect, an invariant and a postcondition, with what is written in their place.
  NOT_FOLLOWED = {
    %w[part Board] => [/^  \/\\ full:: .*$/, '  /\ full:: NotFollowed("app/crossings/operations/board.rb:12", TRUE)'],
    %w[action Depart] => [/^  \/\\ sailing' = (\[sailing EXCEPT !\[sailing_id\]\.status = "departed"\])$/, '  /\ sailing\' = NotFollowed("app/crossings/operations/depart.rb:9", \1)'],
    %w[invariant Sailing_2] => [/^Sailing_2 == (.*)$/, 'Sailing_2 == NotFollowed("app/crossings/aggregates/sailing.rb:10", \1)'],
    %w[postcondition Schedule_ensures] => [/^  \/\\ (after\[sailing_id\]\.aboard = 0)$/, '  /\ NotFollowed("app/crossings/operations/schedule.rb:14", \1)']
  }.freeze

  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk check conformance"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry/.", @folder)
    # A missing signature fails nothing: the check writes it.
    FileUtils.rm_rf(path("sig"))
    File.write(path("pinky.yml"), "search:\n  steps: 3\n  per_kind: 1\n")
    edit("app/crossings/aggregates/sailing.rb", /^    invariant\("nobody/ => "    invariant(\"the sailing has a name\", refusal: :no_name) { |sailing| !sailing.name.empty? }\n\\0")
    Dir[path("app/crossings/flows/*.rb")].each { |file| edit(file, /\n    ensures\(.*?\n    end\n/m => "\n") }
  end

  def teardown = FileUtils.remove_entry(@folder)

  def path(file) = File.join(@folder, file)

  def edit(file, changes)
    file = path(file) unless file.start_with?("/")
    text = File.read(file)
    changes.each { |from, to| text.sub!(from, to) or flunk "nothing in #{file} matches #{from.inspect}" }
    File.write(file, text)
  end

  def pnk(*arguments, released: true)
    RecordedJava.across do |option, more|
      out, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, **more }, RbConfig.ruby, *LIBRARIES, option, *(RELEASED if released), PNK, *arguments, chdir: @folder)
      [out, err, status.exitstatus]
    end
  end

  # The spec as pnk export tla writes it, with its saved result of pnk spec.
  def specified
    out, err, code = pnk("export", "tla", "Crossings::Sailing")
    assert_equal 0, code, out + err
    out, err, code = pnk("spec")
    assert_equal 0, code, out + err
  end

  # The exit code, the report, and the document of --json, when it is asked: each is a check of its own.
  def checked(*arguments, json: true, **)
    out, err, code = pnk("check", *arguments, **)
    assert_empty err.lines.grep_v(/\A(Searching|Proving|Comparing)/), out
    document, = pnk("check", "--json", *arguments, **) if json
    [code, out, document && JSON.parse(document)]
  end

  def rows(document) = document.fetch("conformance").fetch(0).fetch("items").to_h { |item| [[item.fetch("group"), item.fetch("name")], item] }

  def test_a_module_that_does_all_that_its_spec_asks_passes_strict
    specified
    code, out, document = checked("--strict")

    assert_equal 0, code, out
    assert_match(%r{^Conformance of Crossings to spec/Crossings\.tla: 13 of 13 done\n\nDone\n  flow BoardWithPass \(spec/Crossings\.tla:\d+\)\n    searched up to 3 steps, with 1 of each kind}, out)
    assert_match(/^  and 10 more, all proved \(pnk check --json lists every row\)$/, out)
    assert_match(/^Next: nothing for spec\/Crossings\.tla: every row is done\.\n\nThe check passed\./, out)
    refute_match(/^Open|^Not built yet|^pnk spec:|fails with --strict/, out)
    said = document.fetch("conformance").fetch(0)
    assert_equal [0, true, 13, 13, true, "current"], [document.fetch("exit_code"), document.fetch("strict"), *said.values_at("done", "total", "complete"), said.dig("saved", "state")]
    # The twins of the rows that a NotFollowed keeps open.
    NOT_FOLLOWED.each_key { |row| assert_equal %w[done proved], rows(document).fetch(row).values_at("status", "level"), row.join(" ") }
    # The contract file records each row, and the text of the spec that they were compared with (RFC 0016).
    spec = JSON.parse(File.read(path("contracts/crossings.json"))).fetch("spec")
    assert_equal ["spec/Crossings.tla", [["Crossings.tla", Digest::SHA256.file(path("spec/Crossings.tla")).hexdigest]], [], []],
                 [spec.fetch("path"), spec.fetch("files").map(&:values), spec.fetch("outside"), spec.fetch("not_compared")].then { |found| [*found.first(3), []] }
    assert_equal rows(document).map { |(group, name), item| [group, name, item.fetch("status"), item.fetch("level")] }.sort, spec.fetch("rows").map { |row| row.values_at("group", "name", "status", "level") }
    refute JSON.parse(File.read(path("contracts/passes.json"))).key?("spec")
  end

  GIT = { "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_SYSTEM" => File::NULL, "GIT_AUTHOR_NAME" => "t", "GIT_AUTHOR_EMAIL" => "t@example.com",
          "GIT_COMMITTER_NAME" => "t", "GIT_COMMITTER_EMAIL" => "t@example.com" }.freeze

  def git(*arguments)
    out, status = Open3.capture2e(GIT, "git", "-C", @folder, *arguments)
    assert status.success?, out
  end

  # #184: pnk diff --ratchet reads the rows, so one that was done and isn't built any more goes backwards. Its twin is the commit itself.
  def test_the_ratchet_holds_a_row_that_was_done
    specified
    code, out, = checked(json: false)
    assert_equal 0, code, out
    git("init", "-q", "-b", "main")
    git("add", "-A")
    git("commit", "-q", "-m", "the base")
    ratchet = -> { pnk("diff", "main", "--ratchet").then { |said, err, exit_code| [exit_code, said + err] } }
    assert_equal 0, ratchet.call.first

    FileUtils.rm(path("app/crossings/operations/depart.rb"))
    edit("app/crossings.rb", /:depart, / => "")
    # The first check brings the signatures up to date.
    checked(json: false)
    code, out, = checked(json: false)
    assert_equal 0, code, out
    code, said = ratchet.call
    assert_equal 1, code, said
    assert_match(%r{^weakening  Crossings: action Depart: it was done, proved, and is now not built yet
  This goes backwards, and no entry under ratchet: in pinky\.yml lets it\.
  Next: make the code do what action Depart of spec/Crossings\.tla says again}, said)
  end

  def test_a_half_built_module_passes_check_and_fails_strict
    specified
    FileUtils.rm(path("app/crossings/operations/depart.rb"))
    edit("app/crossings.rb", /:depart, / => "")

    code, out, document = checked
    assert_equal 0, code, out
    assert_match(%r{^Conformance of Crossings to spec/Crossings\.tla: 12 of 13 done\n\nNot built yet\n  action Depart \(spec/Crossings\.tla:\d+\)\n    no operation or flow Depart in Crossings\n}, out)
    assert_match(%r{^Next: build action Depart of spec/Crossings\.tla:\d+ \(no operation or flow Depart in Crossings\), then run pnk check again\.\n\nThe check passed\.}, out)
    assert_equal %w[not_built], [rows(document).fetch(%w[action Depart]).fetch("status")]

    code, out, = checked("--strict", json: false)
    assert_equal 1, code, out
    assert_match(%r{\nThe check passed\.\nThe check fails with --strict: spec/Crossings\.tla has 12 of 13 done\. It is listed above\.\nNext: build action Depart of spec/Crossings\.tla:\d+ .*\n\z}, out)
  end

  # Each row that a NotFollowed is in stays open, and Next: says who writes it. The twins are done above.
  def test_a_not_followed_keeps_its_row_open
    specified
    text = File.read(path("spec/Crossings.tla")).sub("EXTENDS Integers, Sequences, TLC\n", "EXTENDS Integers, Sequences, TLC, Pinky\n")
    NOT_FOLLOWED.each_value { |from, to| text.sub!(from, to) or flunk "nothing matches #{from.inspect}" }
    File.write(path("spec/Crossings.tla"), text)

    code, out, document = checked
    assert_equal 0, code, out
    NOT_FOLLOWED.each_key do |row|
      found = rows(document).fetch(row)
      assert_equal "open", found.fetch("status"), row.join(" ")
      assert_match(/\Aa person still has to write .*app\/crossings\/.*\.rb:\d+/, found.fetch("reason"), row.join(" "))
      assert_match(%r{\Awrite in spec/Crossings\.tla:\d+ what the export couldn't follow, then run pnk check again\.\z}, found.fetch("next"), row.join(" "))
      assert_match(/^  #{row.join(" ")} \(spec\/Crossings\.tla:\d+\)\n(    .*\n)*    a person still has to write/, out)
    end
    # Said on its rows, and not again as what Pinky doesn't compare.
    refute_match(/^Not compared by Pinky yet: .*(Board_allowed|Operations|Next \()/, out)
    assert_equal 1, pnk("check", "--strict").last
  end

  # Only a result that is current and passed counts. The twin, a current one that passed, is the first test.
  def test_a_saved_result_of_pnk_spec_that_is_missing_or_stale_is_never_a_pass
    out, err, code = pnk("export", "tla", "Crossings::Sailing")
    assert_equal 0, code, out + err
    result = path("spec/Crossings.result.json")
    # Missing.
    code, out, document = checked("--strict")
    assert_equal [1, "missing"], [code, document.dig("conformance", 0, "saved", "state")], out
    assert_match(%r{^Conformance of Crossings to spec/Crossings\.tla: 13 of 13 done\npnk spec: spec/Crossings\.tla has no saved result of pnk spec}, out)
    assert_match(/its pnk spec result isn't a pass \(missing\)\. It is listed above\.\nNext: run pnk spec Crossings\.\n\z/, out)
    assert_equal 0, pnk("check").last, "progress is not a failure"

    # Stale: its .cfg changed since.
    assert_equal 0, pnk("spec").last
    File.write(path("spec/Crossings.cfg"), "#{File.read(path("spec/Crossings.cfg"))}\\* one more line\n")
    code, out, = checked("--strict", json: false)
    assert_equal 1, code, out
    assert_match(/^pnk spec: spec\/Crossings\.result\.json is about Crossings\.cfg, which changed since\.$/, out)

    # Current, and the design doesn't hold.
    assert_equal 0, pnk("spec").last
    File.write(result, File.read(result).sub('"exit_code": 0', '"exit_code": 1').sub('"broken": []', '"broken": ["Sailing_1"]'))
    code, out, = checked("--strict", json: false)
    assert_equal 1, code, out
    assert_match(/^pnk spec: spec\/Crossings\.result\.json says that the design doesn't hold: Sailing_1\.$/, out)

    # Another build of Pinky: this checkout's own commit when nothing in it changed, or no revision at all when something did, so that
    # nobody knows which build checked the spec. Neither counts.
    assert_equal 0, pnk("spec").last
    document, _, code = pnk("check", "--strict", "--json", released: false)
    saved = JSON.parse(document).dig("conformance", 0, "saved")
    assert_equal [1, false], [code, saved.fetch("pass")], document
    assert_includes %w[stale no_revision], saved.fetch("state")
  end

  # An app without a spec prints nothing new, and --strict asks nothing more of it.
  def test_an_app_without_a_spec_prints_nothing_new
    code, out, document = checked("--strict")
    assert_equal 0, code, out
    refute_match(/Conformance|strict/, out)
    assert_equal [], document.fetch("conformance")
  end

  # A spec's progress is no failure. With --strict, a spec that isn't all done is, and one with no answer is no answer either way, unless
  # the module itself has a problem (RFC 0016, "Which command fails, and when").
  def test_the_exit_codes_with_and_without_strict
    verdict = Pinky::Internal::CLI::Check::Verdict
    spec = Data.define(:error, :complete) do
      def complete? = complete
      def spec = "spec/Crossings.tla"
    end
    done = spec.new(error: nil, complete: true)
    half = spec.new(error: nil, complete: false)
    none = spec.new(error: "SANY can't read it.\nNext: correct it.", complete: false)
    codes = [[done], [half], [none], [half, none]].map { |specs| [false, true].map { |strict| verdict.new([], [], conformance: specs, strict:).code } }
    assert_equal [[0, 0], [0, 1], [2, 2], [2, 2]], codes
    assert_equal [0, 0], [false, true].map { |strict| verdict.new([], [], conformance: [], strict:).code }
    assert_equal 1, verdict.new([], ["app/late.rb"], conformance: [none], strict: true).code, "a problem of the module comes first"
    assert_equal 0, verdict.new([], [], conformance: [none], strict: true).own_code, "the module's own rules have their answer, so its files are written"
  end

  # A long report stays short: 10 rows that aren't done in full, the others named, and the proved ones counted. A searched one keeps its
  # line, with its bounds.
  def test_the_report_of_many_rows_stays_short
    require "pinky-tla"
    require "pinky/internal/tla/conformance/progress"
    tla = Pinky::Internal::TLA
    specs = "#{ROOT}/pinky-tla/test/support/specs"
    spec = RecordedJava.spec("#{specs}/ensures/Crossings.tla", "#{specs}/ensures/Crossings.xml.gz", ["#{specs}/ensures/Crossings.tla", "#{specs}/pinky/Pinky.tla"], library: "#{specs}/pinky")
    row = ->(name, status) { tla::Conformance::Calls::Row.new(name:, status:, reasons: ["it differs"], notes: [], line: 1, paths: 0) }
    calls = [*(1..12).map { |at| row.call("Open#{at}", :open) }, *(1..5).map { |at| row.call("Done#{at}", :done) }, row.call("Real", :searched)]
    saved = tla::Saved::State.new(state: :current, exit_code: 0, problem: nil, next_step: nil)
    progress = tla::Conformance::Progress.new("spec/Crossings.tla", spec, tla::Conformance::Declared.new(rows: [], compared: [], uncompared: []), calls, [], [],
                                              level_of: ->(_) { :proved }, searched: "searched up to 3 steps", saved:)
    said = Pinky::Internal::CLI::Check::Conformance.new(Module.new.tap { |one| one.define_singleton_method(:name) { "Crossings" } }, "spec/Crossings.tla", progress).to_s

    assert_match(/\AConformance of Crossings to spec\/Crossings\.tla: 6 of 18 done\n\nOpen\n/, said)
    assert_equal 10, said.scan(/^  action Open\d+ \(spec/).size
    assert_match(/^And 2 more:\n  action Open11 \(open\)\n  action Open12 \(open\)$/, said)
    assert_match(/^Done\n  action Real \(spec\/Crossings\.tla:1\)\n    searched up to 3 steps\n  and 5 more, all proved/, said)
    refute_match(/Done1/, said)
  end

  # A spec can't be compared without pinky-tla, so there is no answer. The twin has it (the first test).
  def test_a_spec_without_pinky_tla_is_no_answer
    specified
    # Without Java too: it isn't asked.
    out, err, status = Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, *LIBRARIES.first(2), PNK, "check", chdir: @folder)
    code = status.exitstatus
    assert_equal 2, code, out
    assert_match(%r{^Conformance of Crossings to spec/Crossings\.tla: no answer, as said below\.$}, out)
    assert_match(%r{\nThe check passed\. .*Created contracts/crossings\.json and contracts/passes\.json\..*\nThe comparison with spec/Crossings\.tla has no answer: pnk check compares a module with its spec only with the gem pinky-tla, which isn't in this app's bundle\.\nNext: add gem "pinky-tla"}, out)
    assert_match(/has no answer: pnk check compares/, err)
  end
end
