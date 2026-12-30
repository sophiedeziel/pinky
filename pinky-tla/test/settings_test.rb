# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# The .cfg of another spec. Each form was given to TLC too, which reads the same or refuses it.
class SettingsTest < Minitest::Test
  include Programs

  def read(text) = TLA::Export::Settings.new("spec/Passes.cfg", text)

  def test_what_a_cfg_gives
    found = read("CONSTANTS\n  A = {1,\n    \"(* y\", {b}} (* {3} *)\n  B <- B_tried \\* C = 4\n  Limit_80 =[Crew] 3\nCHECK_DEADLOCK FALSE\nINIT Init NEXT Next\nPROPERTY Up\n")
    named = TLA::Export::Values::Named

    assert_equal [1, "(* y", [named.new(name: "b")]], found.given.fetch("A").value
    assert_equal [true, named.new(name: "B_tried"), 4], found.given.fetch("B").to_h.values_at(:arrow, :value, :line)
    assert_equal ["Crew", 3], found.given.fetch("Limit_80 of Crew").to_h.values_at(:of, :value)
    assert_equal ["PROPERTY Up"], found.others
    assert_equal ["SPECIFICATION Spec"], read("SPECIFICATION Spec").others
  end

  def test_what_tlc_refuses_or_pinky_does_not_know_is_refused_with_its_line
    {
      "INVARIANTS\n  A, B" => '2: Pinky can\'t read ","', "INIT Init Again" => '1: Pinky can\'t read "Again"', "INVARIANT A!x" => '1: Pinky can\'t read "!"', "INVARIANTS\fA" => '1: Pinky can\'t read "\\f"',
      "CONSTANT A = 0..5" => '1: Pinky can\'t read "."', "CONSTANT A = {-1}" => '1: Pinky can\'t read "-"', "CONSTANT A = {3000000000}" => '1: Pinky can\'t read "3000000000"', "CONSTANT A = {1" => "1: Pinky can't read the end of the file",
      "CONSTANT A = \"x \\* y\"" => "1: Pinky can't read \"\\\"\"", "INVARIANT A (* B" => '1: Pinky can\'t read "(*"', "invariants A" => '1: Pinky can\'t read "invariants"', "CONSTANTS A = {1}\nA = {2}" => "2: A is given twice"
    }.each { |text, words| assert_no_answer(/\Aspec\/Passes\.cfg:#{Regexp.escape(words)}/) { read(text) } }
  end
end
