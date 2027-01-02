# frozen_string_literal: true

require "minitest/autorun"
require "pinky-cli"
require "pinky-tla"

# `pnk diff BASE --ratchet` in a module with a spec (#184; RFC 0016, "The ratchet", "Loosening it"). The contracts and what is on disk are
# given as plain values, as pnk diff gives them, so no test needs Git, Java or a build of Pinky with a revision. Each case comes with its
# twin, which passes. ratchet_test.rb runs the whole command.
class RatchetSpecTest < Minitest::Test
  Contract = Pinky::Internal::Contract
  Judged = Pinky::Internal::CLI::Ratchet::Judged
  Settings = Pinky::Internal::CLI::Settings
  Saved = Pinky::Internal::TLA::Saved
  Report = Pinky::Internal::CLI::Diff::Report
  Compared = Pinky::Internal::CLI::Diff::Compared
  SHA = "a" * 64
  CODE = ["app/passes/operations/use_rides.rb"].freeze
  PASS = Saved::State.new(state: :current, exit_code: 0, problem: nil, next_step: nil)

  def row(name, status = "done", level = "proved", group: "action") = Contract::Row.new(group:, name:, status:, level: (level if status == "done"))

  ROWS = %w[Issue UseRides].freeze

  def spec(rows: ROWS.map { |name| row(name) }, outside: [], not_compared: [], sha: SHA)
    Contract::Spec.new(path: "spec/Passes.tla", files: [Contract::Fingerprint.new(name: "Passes.tla", sha256: sha)], rows:, outside:, not_compared:)
  end

  def contract(spec = self.spec)
    search = Contract::Search.new(steps: 5, per_kind: 2, states: 200_000, inputs: 10_000, values: "field_limits_and_samples", exhausted: true, steps_covered: 5)
    Contract.new(format: Contract::FORMAT, module: "Passes", calls: [], rules: [], search:, constants: [], aggregates: [], events: [], spec:)
  end

  def ratchet(entries) = entries ? "ratchet:\n  Passes:\n#{entries.gsub(/^/, "    ")}" : ""

  # What --ratchet says, from the contract of the base commit and the one now. `based` and `written` are the entries of pinky.yml at the
  # base commit and now. `disk` is the fingerprint of the spec's file on disk, and `saved` what pnk spec saved.
  def judged(was, now, based: nil, written: based, changed: CODE, disk: SHA, saved: PASS, exists: true)
    names = ["Passes"]
    on_disk = Judged::OnDisk.new(path: "spec/Passes.tla", exists:, files: { "Passes.tla" => disk }, saved:)
    changes = Contract::Comparison.of_app({ "Passes" => was }, { "Passes" => now })
    judged = Judged.new(was: { "Passes" => was }, now: { "Passes" => now }, changes:, written: Settings.ratchet_of(ratchet(written), names),
                        based: Settings.ratchet_of(ratchet(based), names), base: "main", changed:, uncommitted: [], paths: { "Passes" => "contracts/passes.json" },
                        specs: { "Passes" => on_disk })
    [judged.code, Report.new(Compared.new(base: "main", commit: "f" * 40, shared: nil, changes:, ratchet: judged)).to_s]
  end

  # A row that was done and is open goes backwards, and no entry can let it: the spec still asks for it. Its twin stays done.
  def test_a_row_that_was_done_and_is_open
    code, said = judged(contract, contract(spec(rows: [row("Issue"), row("UseRides", "open")])))
    assert_equal 1, code
    assert_includes said, "weakening  Passes: action UseRides: it was done, proved, and is now open\n#{BACKWARDS}\n" \
                          "  Next: make the code do what action UseRides of spec/Passes.tla says again, then run pnk check."
    assert_equal [0, false], judged(contract, contract).then { |found, words| [found, words.include?("weakening")] }
  end

  BACKWARDS = "  This goes backwards, and no entry under ratchet: in pinky.yml lets it."
  LOWER = "lower:\n  - { action: UseRides, to: searched, because: \"the fare table\" }\n"

  # A lower level needs lower:, from the base commit, and it works once. Its twin has the entry.
  def test_a_row_at_a_lower_level
    searched = contract(spec(rows: [row("Issue"), row("UseRides", "done", "searched")]))
    code, said = judged(contract, searched)
    assert_equal 1, code
    assert_includes said, "weakening  Passes: action UseRides: it was done, proved, and is now done, searched\n#{BACKWARDS}\n" \
                          "  Next: if this is meant, a change of its own adds this under ratchet: Passes: in pinky.yml, and a person approves it: " \
                          "lower: [{ action: UseRides, to: searched, because: \"…\" }]. Else change the code back."

    code, said = judged(contract, searched, based: LOWER)
    assert_equal 0, code, said
    assert_includes said, "  Allowed by pinky.yml, at line 4: lower: the action UseRides of the spec to searched, because: the fare table"
    # Not lower than the entry says.
    assert_equal 1, judged(contract, contract(spec(rows: [row("Issue"), row("UseRides", "done", "runtime")])), based: LOWER).first
    # Used: proved again, with the entry still there.
    code, said = judged(searched, contract, based: LOWER)
    assert_equal 1, code
    assert_match(/^refused  Passes: lower: the action UseRides of the spec to searched is in pinky\.yml, at line 4, and this change takes back what it let go$/, said)
  end

  RETIRE = "retire:\n  - { action: UseRides, because: \"passes are used at the gate now\" }\n"
  SPEC = ["spec/Passes.tla"].freeze

  # RFC 0016: a public operation that is retired from the spec and stays a part of a flow. The spec drops its row, and the module still has
  # it, now outside the spec: one entry covers both, in the defining change that drops it. Without the entry, both go backwards.
  def test_a_retired_operation_that_stays_a_part_of_a_flow
    dropped = contract(spec(rows: [row("Issue")], outside: ["UseRides"]))
    code, said = judged(contract, dropped, changed: SPEC)
    assert_equal 1, code
    assert_includes said, "weakening  Passes: action UseRides: it was done, proved, and is gone from spec/Passes.tla\n#{BACKWARDS}\n" \
                          "  Next: if this is meant, a change of its own adds this under ratchet: Passes: in pinky.yml, and a person approves it: " \
                          "retire: [{ action: UseRides, because: \"…\" }]. Else change the code back."
    assert_includes said, "weakening  Passes: outside UseRides: it is new, and not in spec/Passes.tla\n#{BACKWARDS}\n  Next: take UseRides out of the module"

    # The twin: a defining change may use its own entry.
    code, said = judged(contract, dropped, written: RETIRE, changed: [*SPEC, "pinky.yml"])
    assert_equal 0, code, said
    assert_equal 2, said.scan("Allowed by pinky.yml, at line 4: retire: the action UseRides of the spec").size
    # Its work is done once no caller has it: the module exposes it to flows only, so it is outside the spec no more.
    hidden = contract(spec(rows: [row("Issue")]))
    code, said = judged(dropped, hidden, based: RETIRE)
    assert_equal 0, code, said
    assert_match(/^done  Passes: retire: the action UseRides of the spec, at line 4 of pinky\.yml, has done its work$/, said)
    # Once the code no longer had it, the same entry can't let it come back.
    code, said = judged(hidden, dropped, based: RETIRE)
    assert_equal 1, code
    assert_match(/^refused  Passes: retire: the action UseRides of the spec is in pinky\.yml, at line 4, and this change takes back what it let go$/, said)
  end

  # A new entry has to name a row of the base commit. Its twin does.
  def test_a_new_entry_that_names_no_row
    error = assert_raises(Pinky::Internal::CLI::Failure) { judged(contract, contract, written: RETIRE.sub("UseRides", "Refund"), changed: ["pinky.yml"]) }
    assert_equal "pinky.yml, line 4: main has no row action Refund in the spec of Passes.\nNext: write the row as pnk diff prints it, such as action: Issue.", error.message
    assert_equal 0, judged(contract, contract, written: RETIRE, changed: ["pinky.yml"]).first
  end

  # What the spec marks as not compared has its reason there, so it needs no entry.
  def test_a_row_that_the_spec_no_longer_compares
    code, said = judged(contract, contract(spec(rows: [row("Issue")], not_compared: ["UseRides"])), changed: SPEC)
    assert_equal 0, code, said
    assert_includes said, "shown  Passes: action UseRides: spec/Passes.tla marks it as not compared now, and says why there"
  end

  # RFC 0016: the rows count only if they were compared with the spec as it is. Its twin was.
  def test_rows_compared_with_another_text_of_the_spec
    code, said = judged(contract, contract, disk: "b" * 64)
    assert_equal 1, code
    assert_includes said, "refused  spec/Passes.tla: contracts/passes.json has rows that were compared with another text of Passes.tla than there is now\n" \
                          "  Next: run pnk check, and commit what it writes. Then run this again."
    assert_equal 1, judged(contract, contract, exists: false).first
    assert_equal 0, judged(contract, contract).first
    # A spec with another text is shown, in the defining change that edits it, and its rows count.
    code, said = judged(contract, contract(spec(sha: "b" * 64)), changed: SPEC, disk: "b" * 64)
    assert_equal 0, code, said
    assert_includes said, "shown  Passes: spec: spec/Passes.tla has another text of Passes.tla, so a row may ask for something else now. A person approves that\n"
    # The first contract with rows.
    code, said = judged(contract(nil), contract)
    assert_equal 0, code, said
    assert_includes said, "compatible  Passes: spec: it is compared with spec/Passes.tla now: 2 of 2 rows done\n"
  end

  # A spec whose contract has no rows, such as after a check without Java, shows nothing of how far it is built.
  def test_a_spec_whose_contract_has_no_rows
    code, said = judged(contract(nil), contract(nil))
    assert_equal 1, code
    assert_includes said, "refused  spec/Passes.tla: contracts/passes.json has no rows of it, so nothing shows how far Passes does what it asks"
    assert_equal 0, judged(contract(nil), contract(nil), exists: false).first
  end

  # #184: a Gemfile alone that moves Pinky's build needs pnk spec again, since a defining change has a pnk spec that passed on every spec
  # as it is now. What pnk spec saved is then of another build. Its twin ran pnk spec again.
  def test_a_gemfile_alone_that_moves_the_build_needs_pnk_spec_again
    Dir.mktmpdir do |folder|
      path = "#{folder}/spec/Passes.tla"
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "---- MODULE Passes ----\n====\n")
      File.write(Saved.file(path), Saved.text(path, exit_code: 0, broken: [], never_ran: [], steps: 5, states: 10, files: [path], revision: "old"))
      code, said = judged(contract, contract, changed: ["Gemfile", "Gemfile.lock"], saved: Saved.of(path, revision: "new"))
      assert_equal 1, code
      assert_includes said, "refused  spec/Passes.tla: this is a defining change, and pnk spec didn't pass on the spec as it is now: #{folder}/spec/Passes.result.json was checked " \
                            "with another build of Pinky (old)\n  Next: run pnk spec Passes again, and commit what it writes. Then run this again."
      assert_equal 0, judged(contract, contract, changed: ["Gemfile", "Gemfile.lock"], saved: Saved.of(path, revision: "old")).first
      # An implementing change doesn't run pnk spec.
      assert_equal 0, judged(contract, contract, saved: Saved.of(path, revision: "new")).first

      # #184: without a Git revision, a saved result never counts, so --ratchet refuses it. The twin above has one.
      code, said = judged(contract, contract, changed: ["Gemfile"], saved: Saved.of(path, revision: nil))
      assert_equal 1, code
      assert_match(/^refused  spec\/Passes\.tla: this is a defining change, and pnk spec didn't pass on the spec as it is now: .*never counts: /, said)
    end
  end

  # Without pinky-tla, what pnk spec saved can't be read, and a defining change is refused.
  def test_a_defining_change_without_pinky_tla
    unread = Judged::Unread.new(problem: "pnk diff --ratchet reads what pnk spec saved only with the gem pinky-tla", next_step: "add it")
    code, said = judged(contract, contract, changed: ["Gemfile"], saved: unread)
    assert_equal 1, code
    assert_includes said, "refused  spec/Passes.tla: pnk diff --ratchet reads what pnk spec saved only with the gem pinky-tla\n  Next: add it. Then run this again."
  end

  # A row's entry can't name two rows, or a row and a rule.
  def test_an_entry_of_a_row_is_read
    wrong = ->(entry) { assert_raises(Pinky::Internal::CLI::Failure) { Settings.ratchet_of(ratchet(entry), ["Passes"]) }.message }
    assert_match(/names action: and invariant:/, wrong.call("retire:\n  - { action: A, invariant: B, because: \"x\" }\n"))
    assert_match(/names a row of the spec and a rule/, wrong.call("retire:\n  - { action: A, of: Pass, because: \"x\" }\n"))
    assert_match(/the level of a row is one of proved, searched, vacuous, design_only, runtime/, wrong.call("lower:\n  - { action: A, to: fast, because: \"x\" }\n"))
    assert_match(/field: under retire: names what a spec has/, wrong.call("retire:\n  - { field: Pass.rides, because: \"x\" }\n"))
    read = Settings.ratchet_of(ratchet("lower:\n  - { invariant: Passes_1, to: searched, because: \"x\" }\n"), ["Passes"]).of("Passes").lowered_rows
    assert_equal [["invariant", "Passes_1", "searched"]], read.map { |one| [one.group, one.name, one.to] }
  end
end
