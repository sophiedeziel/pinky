# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/edited"

# How the files of the other spec are read once a person changed them: each form in its .cfg, the values to try, and what can't be read.
class ExportEditedFilesTest < Minitest::Test
  include Edited

  TRIED = /^  TopUp_rides = .*$/

  def test_every_form_of_a_rule_in_the_cfg_is_read
    real_java
    ["INVARIANTS Fields Pass_1\n", "INVARIANT Fields\nINVARIANT\tPass_1\n", "INVARIANTS\n  \\* mine\n  Fields\n\tPass_1\n",
     "INVARIANTS\n  Fields\n  \\* see (* here\n  Pass_1\n  \\* and *)\n", "INVARIANTS (* not (* yet *) Pass_2 *) Fields Pass_1\n", "INVARIANT Fields INVARIANT Pass_1\n",
     "INVARIANTS\n  Fields\n\n  Pass_1 \\* never below zero\n", "INVARIANTS Fields \\* mine\r  Pass_1\n"].each do |form|
      assert_match(/^INVARIANTS\n(?:  \w+\n)*  Passes_Pass_1\n/, desk(cfg: { RULES => form }).cfg, form)
    end
    ["INVARIANTS\n  Fields\n  \\* Pass_1\n", "INVARIANTS\n  Fields\n  (* off: Pass_1 *)\n"].each { |off| refute_match(/Passes_Pass_1/, desk(cfg: { RULES => off }).cfg, off) }
    message = assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: it names Pass_9, which spec/Passes\.tla doesn't define\.\nNext: take it out there, or define it in spec/Passes\.tla\.}) { desk(cfg: { RULES => "INVARIANTS\n  Fields\n  Pass_9\n" }) }

    assert_equal "  Pass_9", File.readlines(path("spec/Passes.cfg"), chomp: true).fetch(message[/cfg:(\d+)/, 1].to_i - 1)
    assert_no_answer(%r{\Aspec/Passes\.cfg:\d+: it names Few, which spec/Passes\.tla doesn't define\.\nNext: name another one there}) { desk(cfg: { /^  TopUp_rides <?[-=] .*/ => "  TopUp_rides <- Few" }) }
    assert_no_answer(%r{spec/Passes\.cfg:\d+: Pinky can't read "," there}) { desk(cfg: { RULES => "INVARIANTS Fields, Pass_1\n" }) }
  end

  def test_a_range_is_read_and_what_is_not_tried_of_it_is_named
    real_java
    ranged = lambda do |values|
      desk(cfg: { TRIED => "  TopUp_rides <- TopUp_rides_tried" }, tla: { "\nInit ==" => "\nTopUp_rides_tried == #{values}\n\nInit ==" }).cfg
    end
    cfg = ranged.call("0..5")

    assert_match(/^  Passes_TopUp_rides = \{0, 1, 2\}$/, cfg)
    assert_match(/^\\\*   Passes_TopUp_rides: 3 to 5\n\\\* A call that needs one of these never runs here, so TLC says nothing about it, also when it finds no error\.$/, cfg)
    assert_match(/^\\\*   Passes_TopUp_rides: 3, 50000$/, ranged.call("0..3 \\cup {50000}"))
    refute_match(/Passes_TopUp_rides:|never runs/, ranged.call("0..2"))
    assert_no_answer(%r{spec/Passes\.tla:\d+: Pinky can't use this in another spec yet: values that aren't written out}) { ranged.call("(0..5) \\ {3}") }
  end

  def test_a_set_on_two_lines_is_read_whole
    real_java

    assert_match(/^  Passes_TopUp_rides = \{0, 1, 2\}$/, desk(cfg: { TRIED => "  TopUp_rides = {0, 1,\n    2}" }).cfg)
  end

  def test_what_can_not_be_read_or_found_is_named
    real_java
    desk
    modules = @apps.map { |name| Object.const_get(name) }
    export = -> { TLA::Export.of(Desk.const_get(:Till), modules, folder: @folder, specs: ["spec"]) }
    { "tla" => "Passes.tla", "cfg" => "Passes.cfg" }.each_value do |file|
      text = File.read(path("spec/#{file}"))
      File.delete(path("spec/#{file}"))
      File.symlink("nowhere", path("spec/#{file}"))
      assert_no_answer(/spec\/#{file}/) { export.call }
      File.delete(path("spec/#{file}"))
      File.binwrite(path("spec/#{file}"), "\xFF#{text}")
      assert_no_answer(/\Aspec\/#{file} isn't text in UTF-8/) { export.call }
      File.write(path("spec/#{file}"), text)
      File.chmod(0, path("spec/#{file}"))
      assert_no_answer(/\APinky can't read spec\/#{file}: Permission denied/) { export.call } unless Process.uid.zero?
      File.chmod(0o644, path("spec/#{file}"))
    end
    File.rename(path("spec/Passes.tla"), path("spec/passes.tla"))

    assert_equal ["spec/passes.tla isn't used: the spec of Passes has to be called Passes.tla, in that case."], notes(export.call)
  end
end
