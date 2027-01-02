# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# The saved result of pnk spec, as pnk check reads it, without Java (RFC 0016, "Checking a spec"). Only a current result with exit code
# 0 is a pass: one that is missing, stale, without a revision, or about a broken design never is (#183).
class SavedTest < Minitest::Test
  include Programs

  REVISION = "2222222222222222222222222222222222222222"

  # Crossings uses Passes, as a spec that connects to another one does.
  def spec
    write("spec/Passes.tla", "---- MODULE Passes ----\n====\n")
    write("spec/Crossings.cfg", "INIT Init\n")
    write("spec/Crossings.tla", "---- MODULE Crossings ----\n====\n")
  end

  def save(spec, exit_code: 0, revision: REVISION, broken: [], never_ran: [], **)
    files = %w[Crossings.tla Passes.tla Crossings.cfg].map { |name| File.join(File.dirname(spec), name) }
    TLA::Saved.write(spec, TLA::Saved.text(spec, exit_code:, broken:, never_ran:, steps: 5, states: 49, files:, revision:, **))
  end

  def test_a_current_result_with_exit_code_0_is_a_pass
    file = save(spec)

    assert_equal path("spec/Crossings.result.json"), file
    state = TLA::Saved.of(spec, revision: REVISION)
    assert_equal [:current, 0, nil], [state.state, state.exit_code, state.problem]
    assert_predicate state, :pass?
    # A file that it doesn't use can come and go.
    write("spec/Tickets.tla", "---- MODULE Tickets ----\n====\n")
    assert_predicate TLA::Saved.of(spec, revision: REVISION), :pass?
  end

  def test_a_missing_result_is_never_a_pass
    state = TLA::Saved.of(spec, revision: REVISION)

    assert_equal :missing, state.state
    refute_predicate state, :pass?
    assert_match(/Crossings\.tla has no saved result of pnk spec/, state.problem)
    assert_equal "run pnk spec Crossings.", state.next_step
  end

  # #162: a change in a spec that this one uses makes its result stale, even if only pnk spec Passes was run.
  def test_a_change_in_any_file_that_it_depends_on_makes_it_stale
    { "Crossings.tla" => "---- MODULE Crossings ----\n\\* changed\n====\n", "Passes.tla" => "---- MODULE Passes ----\nMax == 3\n====\n", "Crossings.cfg" => "INIT Init\nNEXT Next\n" }.each do |name, text|
      save(spec)
      write("spec/#{name}", text)
      state = TLA::Saved.of(path("spec/Crossings.tla"), revision: REVISION)

      assert_equal :stale, state.state, name
      refute_predicate state, :pass?
      assert_match(/is about #{Regexp.escape(name)}, which changed since/, state.problem)
    end
    save(spec)
    File.delete(path("spec/Passes.tla"))
    assert_equal :stale, TLA::Saved.of(path("spec/Crossings.tla"), revision: REVISION).state
  end

  def test_a_result_of_another_build_is_stale
    save(spec)
    state = TLA::Saved.of(path("spec/Crossings.tla"), revision: "3333333333333333333333333333333333333333")

    assert_equal :stale, state.state
    assert_match(/checked with another build of Pinky \(2{40}\)/, state.problem)
  end

  # Two builds with the same version and no revision: the result of the first never counts for the second, and nothing that pnk spec
  # does can change it.
  def test_without_a_revision_a_result_never_counts
    save(spec, revision: nil)
    [nil, REVISION].each do |now|
      state = TLA::Saved.of(path("spec/Crossings.tla"), revision: now)

      assert_equal :no_revision, state.state
      refute_predicate state, :pass?
      assert_match(/\Ainstall a release of Pinky from RubyGems, or Pinky from Git, unchanged/, state.next_step)
    end
    save(spec)
    assert_equal :no_revision, TLA::Saved.of(path("spec/Crossings.tla"), revision: nil).state
  end

  def test_a_current_result_of_a_broken_design_is_no_pass
    save(spec, exit_code: 1, broken: ["Sailing_1"], never_ran: ["Board"])
    state = TLA::Saved.of(path("spec/Crossings.tla"), revision: REVISION)

    assert_equal [:current, 1], [state.state, state.exit_code]
    refute_predicate state, :pass?
    assert_match(/doesn't hold: Sailing_1, Board never ran\./, state.problem)
  end

  # RFC 0030: each rule about a run keeps the fairness that it holds under, for the progress report. A P ~> Q whose P no run reaches
  # is no pass, in --strict either. Its twin is the pass above, which has neither.
  def test_the_fairness_of_each_rule_about_a_run_is_kept_and_a_rule_that_checked_nothing_is_no_pass
    save(spec, fairness: { "Settles" => ["WF_vars(Settle /\\ Next)"], "Ticks" => [] })
    state = TLA::Saved.of(path("spec/Crossings.tla"), revision: REVISION)
    assert_predicate state, :pass?
    assert_equal({ "Settles" => ["WF_vars(Settle /\\ Next)"], "Ticks" => [] }, state.fairness)

    save(spec, exit_code: 1, checked_nothing: ["RefundSettles"])
    state = TLA::Saved.of(path("spec/Crossings.tla"), revision: REVISION)
    refute_predicate state, :pass?
    assert_match(/doesn't hold: RefundSettles checked nothing\./, state.problem)
  end

  # A result written before RFC 0030 has neither list. It is read, and stale anyway, since another build wrote it.
  def test_a_result_without_fairness_is_read
    file = save(spec)
    File.write(file, File.read(file).sub(/  "checked_nothing": \[\],\n  "fairness": \{\},\n/, "").tap { |older| refute_includes older, "fairness" })

    assert_equal [:current, {}], TLA::Saved.of(path("spec/Crossings.tla"), revision: REVISION).then { |state| [state.state, state.fairness] }
  end

  # Nobody edits it: a file that pnk spec didn't write could say anything.
  def test_a_result_that_pinky_did_not_write_is_unreadable
    file = save(spec)
    text = File.read(file)
    ["", "{", "[]", text.sub('"format": 1', '"format": 2'), text.sub('"exit_code": 0', '"exit_code": 2'), text.sub('"Passes.tla"', '"../Passes.tla"'), text.sub('"Passes.tla"', '"other/Passes.tla"'),
     text.sub(/"files": \{.*?\}/m, '"files": {}'), text.sub('"broken": []', '"broken": "none"'), text.sub('"checked_nothing": []', '"checked_nothing": [1]'),
     text.sub('"fairness": {}', '"fairness": {"Settles": "WF_vars(Next)"}')].each do |wrong|
      File.write(file, wrong)
      state = TLA::Saved.of(path("spec/Crossings.tla"), revision: REVISION)

      assert_equal :unreadable, state.state, wrong
      refute_predicate state, :pass?
    end
  end

  def test_the_same_result_gives_the_same_text
    first = File.read(save(spec))

    assert_equal first, File.read(save(spec))
    refute_includes first, @folder
    assert_equal %w[Crossings.cfg Crossings.tla Passes.tla], JSON.parse(first)["files"].keys
  end
end
