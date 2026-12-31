# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/half"

# A half stays as the export writes it, and something that it names says less. That would hide what the call does too, so all that a half
# names is what the export writes there, but for what Halves#named lists.
class ExportHalfNamesTest < Minitest::Test
  include Half

  # MarkTill takes a code up to a number that needs a name of its own.
  LARGE = MARKED.transform_values { |text| text.sub("input { field :code, Integer, min: 0, max: 2 }", "input { field :code, Integer, min: 0, max: 3_000_000_000 }") }.freeze
  # Nobody can follow which code MarkTill stores.
  OPEN = MARKED.transform_values { |text| text.sub("[TillMarked.new(code: input.code)]", "[TillMarked.new(code: [input.code].max_by(&:hash))]") }.freeze
  LIMIT = /^Limit_3000000000 == .*$/
  ANY = /^(MarkTill_any_code == NotFollowed\("[^"]*", ).*\)$/

  def test_a_limit_and_the_ids
    real_java
    large = desk(LARGE).tla

    assert_match(/invalid_input:: code \\in 0\.\.Limit_3000000000$/, large)
    assert_nil compare_text(large)
    refused(large, LIMIT, "Limit_3000000000 == 1", /Mall!Leave has Limit_3000000000, which says something else than the export writes for it/)
    refused(large, /^TillIds_given == .*$/, "TillIds_given == TillIds_elsewhere", /Mall!Leave has TillIds_given, which says something else/)
    refused(large, /^ASSUME Mall_Leave_code .*$/, "ASSUME Mall_Leave_code \\subseteq 0..1", /Mall!Leave takes code from a constant whose ASSUME is narrower/)
  end

  # Only the half takes a given till here, so nothing else in Desk would show it.
  def test_the_ids_that_a_missing_part_can_answer
    real_java
    text = desk({
      "exposes :sell, :ride\n" => "exposes :sell\n", "class Left < Pinky::Event; end" => "class Left < Pinky::Event; field :till_id, Pinky::Id; end",
      "def decide(_input) = [Left.new]" => "answers :till_id\n    def decide(input) = [Left.new(till_id: input.known_id)]",
      "    emits Left\n" => "    emits Left\n    input { field :known_id, Pinky::Id }\n", "    part Passes::CheckPass\n    part Desk::CheckTill\n" => "    part Desk::CloseTill\n"
    }).tla

    assert_match(/^Mall_Leave ==\n  \\E till_id \\in TillIds_given :$/, text)
    assert_nil compare_text(text)
    refused(text, /^TillIds_given == .*$/, "TillIds_given == TillIds_elsewhere", /Mall!Leave has TillIds_given, which says something else/)
  end

  # Another module can hold what the half names, and it is found there.
  def test_a_name_from_a_module_that_it_extends
    real_java
    large = desk(LARGE).tla
    limit = large[LIMIT]
    moved = large.sub("#{limit}\n", "").sub("EXTENDS ", "EXTENDS Common, ")
    common = ->(text) { write("spec/Common.tla", "---- MODULE Common ----\nEXTENDS Integers\n#{text}\n====\n") }
    common.call(limit)

    assert_nil compare_text(moved)
    common.call("Limit_3000000000 == 1")
    assert_no_answer(/Mall!Leave has Limit_3000000000, which says something else/) { compare_text(moved) }
  end

  def test_what_nobody_could_follow
    real_java
    open = desk(OPEN).tla
    other = /Mall!Leave has MarkTill_any_code, which says something else/

    assert_nil compare_text(open)
    assert_nil compare_text(open.sub(/^MarkTill_any_code == NotFollowed\("[^"]*"/, "MarkTill_any_code == NotFollowed(\"elsewhere\"")), "the place moves with the code"
    refused(open, ANY, "MarkTill_any_code == {0}", other)
    refused(open, ANY, "\\1{0})", other)
    refused(open, ANY, "Few == {0}\n\\1Few)", other)
    refused(open, /^(MarkTill_keeps\([^)]*\) ==)\s*/, "\\1 after[till_id].status = \"closed\" /\\ ", /MarkTill_keeps asks for something that isn't a rule of its module/)
  end

  # MarkTill writes the kind "plain" and a name that nobody can follow. A rule about both holds by the kind, so what keeps it hides nothing.
  # With the other kind, also in one case only, it would take the call away.
  def test_a_rule_that_the_part_settles_by_a_text
    real_java
    kinds = {
      "class TillOpened < Pinky::Event; end" => "class TillOpened < Pinky::Event; field :kind, String; field :name, String; end",
      "creates(TillOpened) { |_event| new }" => "creates(TillOpened) { |event| new(kind: event.kind, name: event.name) }",
      "  class Till < Pinky::Aggregate\n" => "  class Till < Pinky::Aggregate\n    field :kind, String\n    field :name, String\n" \
                                             "    invariant(\"the main till keeps its name\", refusal: :main, next: \"Stop.\") { |till| till.kind != \"main\" || till.name == \"Main\" }\n",
      "def decide(_input) = [TillOpened.new]" => "input { field :name, String }\n    def decide(input) = [TillOpened.new(kind: \"plain\", name: input.name.strip)]",
      "exposes :close_till, :check_till" => "exposes :close_till, :check_till, :open_till",
      "    part Passes::CheckPass\n    part Desk::CheckTill\n" => "    part Desk::OpenTill\n"
    }
    text = desk(kinds).tla

    assert_match(/^OpenTill_keeps\(.*\n(?:.*\n)*?.*\.kind (?:#|\/=) "main" \\\/ /, text)
    assert_nil compare_text(text)
    assert_nil compare_text(text.sub('kind |-> "plain"', 'kind |-> "other"')), "conformance compares what the part writes"
    limits = /OpenTill_keeps limits kind, which its part doesn't leave open/
    ['"main"', 'IF name = "a" THEN "plain" ELSE "main"', 'IF name = "a" THEN "main" ELSE "plain"', "name"].each do |kind|
      refused(text, 'kind |-> "plain"', "kind |-> #{kind}", limits)
    end
    # The rule asks for the text here, and the part writes another one.
    refused(text, /after\[till_id\]\.kind (?:#|\/=) "main"/, 'after[till_id].kind = "main"', /OpenTill_keeps/)
  end

  # Leave looks at a visit and hands its id on. Desk has no visits, so the export takes that id from OtherKinds.
  def test_an_id_of_a_kind_that_is_not_here
    real_java
    text = desk({
      **MARKED.transform_values { |one| one.sub("    emits TillMarked\n    input { ", "    emits TillMarked\n    input { field :about_id, Pinky::Id; ") },
      "  class Leave < Pinky::Flow\n" => "  class CheckVisit < Pinky::Operation\n    reads Visit\n    answers :status\n  end\n  class Leave < Pinky::Flow\n",
      "    part EndVisit\n    part Desk::MarkTill\n" => "    part CheckVisit\n    part Desk::MarkTill, about_id: :visit_id\n"
    }).tla

    assert_match(/visit_id \\in OtherKinds/, text)
    assert_nil compare_text(text)
    refused(text, "visit_id \\in OtherKinds", "visit_id \\in TillIds_given", /Mall!Leave says something else here than the code/)
  end

  # The half names the set of what MarkTill stores, and only that set names the limit.
  def test_what_only_a_name_in_the_half_names
    real_java
    text = desk(OPEN.transform_values { |one| one.sub("    field :code, Integer, min: 0, max: 2\n    invariant", "    field :code, Integer, min: 0, max: 3_000_000_000\n    invariant") }).tla

    assert_match(/^MarkTill_any_code == NotFollowed\(.*0\.\.Limit_3000000000\)$/, text)
    refute_match(/Limit_/, text[/^Mall_Leave\(.*?(?=\n\n)/m])
    assert_nil compare_text(text)
    refused(text, LIMIT, "Limit_3000000000 == 1", /Mall!Leave has Limit_3000000000, which says something else/)
  end

  # A .cfg says how much is tried. With another definition in the place of one that the half names, it would say what is allowed.
  def test_what_the_cfg_may_replace
    real_java
    export = desk(LARGE)
    with = lambda do |text|
      write("spec/Desk.cfg", text)
      compare_text(export.tla)
    end

    assert_nil with.call(export.cfg)
    assert_nil with.call(export.cfg.sub(/^  Limit_3000000000 = \d+$/, "  Limit_3000000000 = 9").tap { |text| refute_equal export.cfg, text })
    assert_nil with.call(export.cfg.sub(/^  TillIds = \{.*\}$/, "  TillIds = {one}").tap { |text| refute_equal export.cfg, text })
    ["TillIds_given <- TillIds", "TillIds_given = {}", "Mall_Leave <- Init", "PassIds_given <-[Passes] TillIds"].each do |line|
      assert_no_answer(/Desk\.cfg:\d+ puts something else in the place of #{line[/\w+/]}, which is no constant and no limit/) { with.call("#{export.cfg}  #{line}\n") }
    end
  end

  # With a constant in the place of a definition, the .cfg would say what the half allows (storefront's second review of #394).
  def test_each_name_stays_the_kind_of_thing_that_the_export_writes
    real_java
    [[OPEN, "MarkTill_any_code", "{0}"], [LARGE, "Limit_3000000000", "1"], [LARGE, "TillIds_given", "{}"]].each do |changes, name, value|
      export = desk(changes)
      bare = export.tla.sub(/^#{name} == .*\n/, "")
      write("spec/Desk.cfg", "#{export.cfg.gsub(/^  #{name} .*\n/, "")}  #{name} = #{value}\n")
      constant = bare.sub("CONSTANTS\n", "CONSTANTS\n  #{name},\n").sub(/^VARIABLES/, "ASSUME #{name} \\subseteq Int\nVARIABLES")

      assert_no_answer(/Mall!Leave names #{name}, which is no constant of the export: it writes #{name} ==/) { compare_text(constant) }
      write("spec/Desk.cfg", export.cfg)
      assert_no_answer(/Mall!Leave names #{name}, which is no variable of the export/) { compare_text(bare.sub(/^VARIABLES /, "VARIABLES #{name}, ")) }
    end
  end

  # What such an edit hides: TLC finds the broken rule in the spec as exported, and nothing in the edited one. So Connection has to refuse it.
  def test_tlc_finds_nothing_in_a_spec_that_was_edited_so
    real_java
    export = desk(OPEN)
    never = { more: "\nNever_marked == \\A one \\in DOMAIN till : till[one].code = 0\n", rules: ["Never_marked"], steps: 3 }
    name = "MarkTill_any_code"
    constant = export.tla.sub(/^#{name} == .*\n/, "").sub("CONSTANTS\n", "CONSTANTS\n  #{name},\n").sub(/^VARIABLES/, "ASSUME #{name} \\subseteq Int\nVARIABLES")
    edited = export.with(tla: constant, cfg: "#{export.cfg}  #{name} = {0}\n")

    assert_nil check(export, steps: 3), "nothing else is broken"
    assert_equal :invariant, broken(real_java, export, **never)
    assert_nil broken(real_java, edited, **never)
    write("spec/Desk.cfg", edited.cfg)
    assert_no_answer(/Mall!Leave names #{name}, which is no constant of the export/) { compare_text(edited.tla) }
  end

  def test_a_constant_stays_one_with_its_own_assume
    real_java
    export = desk(LARGE)
    text = export.tla
    write("spec/Desk.cfg", export.cfg.gsub(/^  Mall_Leave_code .*\n/, ""))
    defined = text.sub(/^  Mall_Leave_code,?\n/, "").sub(/^ASSUME Mall_Leave_code .*\n/, "").sub(/^VARIABLES.*\n/) { |line| "#{line}Mall_Leave_code == {0}\n" }

    assert_no_answer(/it has no constant Mall_Leave_code, which the export has there/) { compare_text(defined) }
    write("spec/Desk.cfg", export.cfg)
    more = /takes values from a constant with another ASSUME than the export writes/
    less = /takes values from a constant without the ASSUME that the export writes for it/
    refused(text, "ASSUME Mall_Leave_code \\subseteq Int", "ASSUME Mall_Leave_code \\subseteq STRING", more)
    refused(text, /^(ASSUME Mall_Leave_code .*)$/, "\\1\nASSUME Mall_Leave_code = {0}", more)
    refused(text, /^Init ==/, "Few == Mall_Leave_code\nASSUME Few \\subseteq {0}\nInit ==", more)
    refused(text, /^ASSUME Mall_Leave_code .*\n/, "", less)
    refused(text, /^ASSUME TillIds \\cap.*\n/, "", less)
  end

  private

  def refused(text, right, wrong, words)
    changed = text.sub(right, wrong)

    refute_equal text, changed, right.inspect
    assert_no_answer(words) { compare_text(changed) }
  end
end
