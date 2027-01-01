# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/connected"

# Specs that need each other, and specs that were exported before those that they need. Each has its own copy of what it needs from the
# other one, and Pinky compares each copy with the spec that it was copied from (RFC 0016, "Flows"), in either order of export.
class ExportCirclesTest < Minitest::Test
  include Connected

  # Passes also lets a pass open a till, so Desk and Passes use each other. Its flow is written after Desk.
  CIRCLE = {
    "exposes :top_up\n" => "exposes :top_up, :open_desk\n",
    /\z/ => "module Passes\n  class OpenDesk < Pinky::Flow\n    part UseRide\n    part Desk::OpenTill\n  end\nend\n",
    "exposes :close_till, :check_till, to: :flows" => "exposes :open_till, :close_till, :check_till, to: :flows"
  }.freeze
  # Desk uses Passes, Passes uses Mall, and Mall uses Desk.
  THREE = {
    **CIRCLE,
    "    part UseRide\n    part Desk::OpenTill" => "    part UseRide\n    part Mall::EndVisit",
    "exposes :leave\n" => "exposes :leave\n  exposes :end_visit, to: :flows\n",
    "    part Passes::CheckPass\n    part Desk::CheckTill" => "    part Desk::CheckTill"
  }.freeze

  # The spec as Pinky reads it, compared with the others in spec/.
  def connection(name, changes)
    java = real_java
    reader = TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: tools(java)))
    TLA::Connection.new(reader.read(path("spec/#{name}.tla")), app(APP, changes), reader:)
  end

  def test_two_specs_that_use_each_other_in_either_order
    real_java
    [%w[Desk::Till Passes::Pass], %w[Passes::Pass Desk::Till]].each do |order|
      FileUtils.rm_rf(path("spec"))
      first, last = order.map { |name| exports(name, changes: CIRCLE) }

      assert_empty first.notes.grep(/use each other/), order.inspect
      assert_empty last.uses, order.inspect
      assert_equal ["#{last.name} and #{first.name} use each other, and TLA+ lets no two files use each other. So this file doesn't use spec/#{first.name}.tla: " \
                    "it has its own copy of what it needs from there, and Pinky compares each copy with spec/#{first.name}.tla."], last.notes.grep(/use each other/), order.inspect
      [first, last].each { |one| assert_nil connection(one.name, CIRCLE).check(path("spec")), order.inspect }
      assert_nil check(last, steps: 3), order.inspect
    end
  end

  # A mistake made by hand in either side is found, also in the one that is exported last, and in its .cfg alone.
  def test_a_copy_that_says_something_else_than_its_spec
    real_java
    exports("Passes::Pass", "Desk::Till", changes: CIRCLE)
    copy = "Passes_UseRide_allowed(before, pass_id) =="
    allowed = File.read(path("spec/Desk.tla"))[/^#{Regexp.escape(copy)}.*?(?=\n\n)/m] or flunk "no #{copy} in Desk.tla"
    # The names that the original takes are its own.
    passes = File.read(path("spec/Passes.tla"))
    original = passes[/^UseRide_allowed\(before, pass_id\) ==.*?(?=\n\n)/m] or flunk "no UseRide_allowed in Passes.tla"
    write("spec/Passes.tla", passes.sub(original, original.gsub("pass_id", "id")))

    assert_nil connection("Desk", CIRCLE).check(path("spec"))
    write("spec/Passes.tla", passes)
    loose = allowed.sub("> 0", ">= 0").tap { |changed| refute_equal allowed, changed }
    write("spec/Desk.tla", File.read(path("spec/Desk.tla")).sub(allowed, loose))

    assert_no_answer(%r{spec/Desk\.tla:\d+: Passes_UseRide_allowed is a copy of Passes!UseRide_allowed, and says something else than Passes\.tla}) { connection("Desk", CIRCLE).check(path("spec")) }
    # Passes is read beside it, and its own copy of what Desk does is compared too.
    message = assert_no_answer(/Passes_UseRide_allowed is a copy of Passes!UseRide_allowed/) { connection("Passes", CIRCLE).check(path("spec")) }
    assert_match(%r{spec/Desk\.tla:\d+:}, message)
    # A part that Passes doesn't have can't be a copy of one, and a definition that isn't a part may be Desk's own.
    write("spec/Desk.tla", File.read(path("spec/Desk.tla")).sub(loose, "#{allowed}\n\nPasses_Ghost_allowed(before, pass_id) == TRUE\n\nPasses_Note == 1"))

    ghost = assert_no_answer(/Passes_Ghost_allowed is a copy of Passes!Ghost_allowed, and it has no Ghost_allowed: write it as Passes\.tla has it\./) do
      connection("Desk", CIRCLE).check(path("spec"))
    end
    refute_match(/Passes_Note/, ghost)
    # Exported again, the copy is written from the code. The other side was changed by hand, and the code says something else.
    passes = File.read(path("spec/Passes.tla"))
    opened = 'Desk_OpenTill_after(before, till_id) == before @@ (till_id :> [status |-> "open"])'
    write("spec/Passes.tla", passes.sub(opened, opened.sub('"open"', '"closed"')).tap { |changed| refute_equal passes, changed })
    error = assert_raises(TLA::NoAnswer) { exports("Desk::Till", changes: CIRCLE) }
    assert_match(%r{\ADesk can't be exported, since a copy of what one spec says, in another one, says something else:\n  spec/Passes\.tla:\d+: Desk_OpenTill_after is a copy of Desk!OpenTill_after}, error.message)
    assert_match(/\nNext: make the spec and the code say the same/, error.message)
  end

  def test_three_specs_in_a_circle
    real_java
    mall = exports("Desk::Till", "Passes::Pass", "Mall::Visit", changes: THREE)
    %w[Desk Passes Mall].each { |name| assert_nil connection(name, THREE).check(path("spec")), name }

    assert_match(/Mall and Desk use each other/, mall.tla)
    refute_match(/INSTANCE/, mall.tla)
    assert_nil check(mall, steps: 3)
    # Passes has its own copy of what Mall does, and Desk is between the two.
    passes = File.read(path("spec/Passes.tla"))
    ended = passes[/^Mall_EndVisit_after\(before, visit_id\) == .*$/] or flunk "no Mall_EndVisit_after in Passes.tla"
    write("spec/Passes.tla", passes.sub(ended, ended.sub('"over"', '"open"')).tap { |changed| refute_equal passes, changed })

    assert_no_answer(%r{spec/Passes\.tla:\d+: Mall_EndVisit_after is a copy of Mall!EndVisit_after, and says something else than Mall\.tla}) { connection("Mall", THREE).check(path("spec")) }
  end

  # A pass is about an id of any kind. Passes knows the ids of a visit, and Desk doesn't: those are among its OtherKinds.
  def test_ids_that_only_the_other_spec_has_a_name_for
    real_java
    three = { **RICH, "exposes :top_up, :welcome\n" => "exposes :top_up, :welcome, :open_desk\n", **THREE.except("exposes :top_up\n") }
    exports("Desk::Till", "Passes::Pass", changes: three)

    assert_match(/^CONSTANTS\n(?:  \w+,\n)*  Mall_VisitIds,/, File.read(path("spec/Passes.tla")))
    refute_match(/Mall_VisitIds/, File.read(path("spec/Desk.tla")))
    assert_match(/^Passes_Pass == \[.*about_id: AnyId\]$/, File.read(path("spec/Desk.tla")))
    assert_nil connection("Desk", three).check(path("spec"))
  end

  # Desk was exported before Passes was there, so it has its own copy of what it needs from Passes, with a limit that the .cfg makes small.
  def test_a_spec_that_was_exported_before_the_one_it_copies
    real_java
    desk = exports("Desk::Till", changes: RICH)
    exports("Passes::Pass", changes: RICH)

    assert_empty desk.uses
    assert_match(/^Passes_SellPass_keeps\(/, desk.tla)
    assert_nil connection("Desk", RICH).check(path("spec"))
    # Which values each spec tries is its own.
    tried = File.read(path("spec/Desk.tla"))
    write("spec/Desk.tla", tried.sub(/^(Passes_Pass_rides_tried == )\{.*\}$/, '\1{7}').tap { |changed| refute_equal tried, changed })
    write("spec/Passes.tla", File.read(path("spec/Passes.tla")).sub(/^Init ==/, "Pass_rides_tried == {0, 1}\n\nInit =="))

    assert_nil connection("Desk", RICH).check(path("spec"))
    # Desk's copy runs with the small number of its own .cfg, and Passes with its own.
    cfg = File.read(path("spec/Passes.cfg"))
    write("spec/Passes.cfg", cfg.sub(/^  Limit_80 = \d+$/, "  Limit_80 = 4").tap { |changed| refute_equal cfg, changed })

    assert_no_answer(%r{spec/Desk\.tla:\d+: Passes_SellPass_keeps is a copy of Passes!SellPass_keeps, and \S*spec/Desk\.cfg puts 3 in the place of Limit_80 for it, where \S*spec/Passes\.cfg puts 4 for Passes}) do
      connection("Desk", RICH).check(path("spec"))
    end
    write("spec/Desk.cfg", File.read(path("spec/Desk.cfg")).sub(/^  Limit_80 = \d+$/, "  Limit_80 = 4"))

    assert_nil connection("Desk", RICH).check(path("spec"))
    # Mall uses both, and its .cfg gives the copy and the original the same number.
    mall = exports("Mall::Visit", changes: RICH)

    assert_equal %w[spec/Desk.tla spec/Passes.tla], mall.uses
    assert_match(/^  Limit_80 =\[Desk\] 4$/, mall.cfg)
    write("spec/Mall.cfg", mall.cfg.sub("Limit_80 =[Desk] 4", "Limit_80 =[Desk] 3"))

    assert_no_answer(%r{spec/Desk\.tla:\d+: Passes_SellPass_keeps is a copy of Passes!SellPass_keeps, and \S*spec/Mall\.cfg puts 3 in the place of Limit_80 for it, where \S*spec/Mall\.cfg puts 4 for Passes}) do
      connection("Mall", RICH).check(path("spec"))
    end
  end

  # The original of a copy may reach a limit through a third module, here one written by hand. The number that counts is then the one that
  # its .cfg puts in the place of the limit of that module. (Desk's own copy can't go through Names: Calls lets it use only operations there.)
  def test_a_limit_in_a_third_module
    real_java
    exports("Desk::Till", "Passes::Pass", changes: RICH)
    write("spec/Names.tla", "---- MODULE Names ----\nEXTENDS Integers, Sequences\n\nLimit_80 == 80\n\nFits(text) == Len(text) = Limit_80 \\/ Len(text) < Limit_80\n\nOperations == FALSE\n\nEnvironment == FALSE\n\nNext == Operations \\/ Environment\n\n====\n")
    limit = "Len(after[pass_id].name) = Limit_80 \\/ Len(after[pass_id].name) < Limit_80"
    number = ->(file, value) { write(file, File.read(path(file)).sub(/^  Limit_80 = \d+$/, "\\0\n  Limit_80 =[Names] #{value}")) }
    write("spec/Passes.tla", File.read(path("spec/Passes.tla")).sub(/^Limit_80 == 80$/, "Names == INSTANCE Names\n\n\\0").sub(limit, "Names!Fits(after[pass_id].name)"))
    number.call("spec/Passes.cfg", 4)

    # The original goes through Names, where Passes.cfg makes it 4. Desk's copy has its own limit, which Desk.cfg makes 3.
    assert_no_answer(%r{spec/Desk\.tla:\d+: Passes_SellPass_keeps is a copy of Passes!SellPass_keeps, and \S*spec/Desk\.cfg puts 3 in the place of Limit_80 for it, where \S*spec/Passes\.cfg puts 4 for Passes}) do
      connection("Desk", RICH).check(path("spec"))
    end
    # The same number in both.
    write("spec/Passes.cfg", File.read(path("spec/Passes.cfg")).sub("Limit_80 =[Names] 4", "Limit_80 =[Names] 3"))

    assert_nil connection("Desk", RICH).check(path("spec"))
  end

  # Desk's copy of the rules of a pass says which records its Neighbours_change may make. A copy stricter than Passes.tla hides records
  # that the app has, and a rule of Desk passes that the app breaks.
  def test_a_copy_of_the_rules_of_a_record
    java = real_java
    exports("Desk::Till", "Passes::Pass", changes: RICH)
    desk = File.read(path("spec/Desk.tla"))
    checked = ->(tla) { Data.define(:name, :tla, :cfg).new(name: "Desk", tla:, cfg: File.read(path("spec/Desk.cfg"))) }
    # Passes allows a pass with 2 rides, which only Neighbours_change makes here.
    some = { more: "Few_rides == \\A id \\in DOMAIN passes_pass : passes_pass[id].rides /= 2\n", rules: ["Few_rides"], steps: 3 }

    assert_equal :invariant, broken(java, checked.call(desk), **some)
    assert_nil connection("Desk", RICH).check(path("spec"))
    # Desk's copy says that a pass has at most one ride, which Passes.tla doesn't say. So TLC doesn't find the pass with 2.
    strict = desk.sub("  /\\ record.rides >= 0", "  /\\ record.rides \\in 0..1").tap { |changed| refute_equal desk, changed }

    assert_nil broken(java, checked.call(strict), **some)
    assert_no_answer(%r{spec/Desk\.tla:\d+: Passes_Pass_rules is a copy of the rules that Passes\.tla has for Pass \(Pass_1, Pass_2\), and says something else: make the two the same}) do
      connection("Desk", RICH).check(path("spec"))
    end
    # Passes.tla loosens its own rule instead, and Desk's copies stay as they were.
    write("spec/Desk.tla", desk)
    passes = File.read(path("spec/Passes.tla"))
    write("spec/Passes.tla", passes.sub("pass[pass_id].rides >= 0", "pass[pass_id].rides >= -1").tap { |changed| refute_equal passes, changed })

    message = assert_no_answer(/Passes_Pass_rules is a copy of the rules that Passes\.tla has for Pass/) { connection("Desk", RICH).check(path("spec")) }
    assert_match(/Passes_Pass_2 is a copy of Passes!Pass_2/, message)
    # A rule that is about no record at all says nothing of the one that the copy is given.
    write("spec/Passes.tla", passes.sub("\\A pass_id \\in DOMAIN pass : pass[pass_id].rides >= 0", "\\A pass_id \\in {} : pass[pass_id].rides >= 0").tap { |changed| refute_equal passes, changed })

    assert_no_answer(/Passes_Pass_rules is a copy of the rules that Passes\.tla has for Pass/) { connection("Desk", RICH).check(path("spec")) }
    # Each rule of Passes is about some of the passes, and Desk's copy says it of every pass, which is stricter.
    some = passes.gsub("\\A pass_id \\in DOMAIN pass :", "\\A pass_id \\in DOMAIN pass \\ PassIds_elsewhere :")
    write("spec/Passes.tla", some.tap { |changed| assert_equal 3, changed.scan("PassIds_elsewhere :").size })

    assert_no_answer(%r{spec/Desk\.tla:\d+: Passes_Pass_rules is a copy of the rules that Passes\.tla has for Pass, and Pass_1 is about only some of the records of Pass: write it as \\A pass_id \\in DOMAIN pass : …}) do
      connection("Desk", RICH).check(path("spec"))
    end
    # The same rule, about every pass.
    write("spec/Passes.tla", passes.sub("\\A pass_id \\in DOMAIN pass : pass[pass_id].rides >= 0", "\\A id \\in DOMAIN pass : pass[id].rides >= 0").tap { |changed| refute_equal passes, changed })

    assert_nil connection("Desk", RICH).check(path("spec"))
    # The rules run with the number that each .cfg puts in the place of a limit.
    write("spec/Passes.tla", passes)
    write("spec/Passes.cfg", File.read(path("spec/Passes.cfg")).sub(/^  Limit_80 = \d+$/, "  Limit_80 = 4"))

    message = assert_no_answer(/Passes_Pass_rules is a copy of Passes!Pass_1, and \S*spec\/Desk\.cfg puts 3 in the place of Limit_80 for it, where \S*spec\/Passes\.cfg puts 4 for Passes/) do
      connection("Desk", RICH).check(path("spec"))
    end
    refute_match(/Passes_Pass_rules is a copy of the rules/, message)
  end

  # A copy of the rules of records that the other spec doesn't have can't be compared with anything, and would still say which of those
  # records Neighbours_change may make (#480). The same copy, of records that Passes.tla has, is compared.
  def test_a_copy_of_the_rules_of_records_that_the_other_spec_does_not_have
    real_java
    exports("Desk::Till", "Passes::Pass", changes: RICH)
    desk = File.read(path("spec/Desk.tla"))
    rules = desk[/^Passes_Pass_rules\(record\) ==.*?\n\n/m] or flunk "no Passes_Pass_rules in Desk.tla"
    write("spec/Desk.tla", desk.sub(rules, "#{rules}#{rules.sub("Passes_Pass_rules", "Passes_Ghost_rules")}"))

    message = assert_no_answer(%r{spec/Desk\.tla:\d+: Passes_Ghost_rules is a copy of the rules that Passes\.tla has for Ghost, and Passes\.tla has no records of Ghost, so the copy can't be checked: export Passes\.tla again with those records, or take the copy out\.\n}) do
      connection("Desk", RICH).check(path("spec"))
    end
    refute_match(/Passes_Pass_rules/, message)
  end

  # Desk and Passes use each other, and a pass has a name with a limit. Each export compares its copies with the other spec, and its own .cfg.
  def test_a_limit_in_a_circle
    real_java
    circle = { **RICH, "exposes :top_up, :welcome\n" => "exposes :top_up, :welcome, :open_desk\n", **CIRCLE.except("exposes :top_up\n") }
    [%w[Desk::Till Passes::Pass], %w[Passes::Pass Desk::Till]].each do |order|
      FileUtils.rm_rf(path("spec"))
      last = order.map { |name| exports(name, changes: circle) }.last

      assert_match(/^  Limit_80 = 3$/, last.cfg, order.inspect)
      assert_nil connection(last.name, circle).check(path("spec")), order.inspect
    end
    write("spec/Desk.cfg", File.read(path("spec/Desk.cfg")).sub(/^  Limit_80 = \d+$/, "  Limit_80 = 4"))

    assert_no_answer(/puts 4 in the place of Limit_80 for it, where \S*spec\/Passes\.cfg puts 3 for Passes/) { connection("Desk", circle).check(path("spec")) }
  end
end
