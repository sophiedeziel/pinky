# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/evaluating"

# Each definition of Values.tla with many values: Pinky and TLC have to come to the same. One run of TLC answers for all of
# them, since each start of Java takes about a second.
class EvaluatorAgainstTLCTest < Minitest::Test
  include Evaluating

  LARGEST = 2**31 - 1

  # What neither evaluates, with TLC's reason, and its number where it has one (tlc2.output.EC).
  REFUSED = {
    ["Div", 5, 0] => [2179, 'The second argument of \\div is 0.'],
    ["Div", 5, -2] => [2169, "The second argument of \\div should be a positive number, but instead it is:\n-2"],
    ["Mod", 5, 0] => [2169, "The second argument of % should be a positive number, but instead it is:\n0"],
    ["Mod", 5, -2] => [2169, "The second argument of % should be a positive number, but instead it is:\n-2"],
    ["Less", "a", 1] => [2266, "The first argument of < should be an integer, but instead it is:\n\"a\""],
    ["InNat", "a"] => [2158, "Attempted to check if the value:\n\"a\"\nis an element of Nat."],
    ["InInt", "a"] => [2158, "Attempted to check if the value:\n\"a\"\nis an element of Int."],
    ["InText", 1] => [2158, "Attempted to check if the value:\n1\nis an element of STRING."],
    ["Same", 1, "a"] => [nil, "Attempted to check equality of integer 1 with non-integer:\n\"a\""],
    ["In", "a", [1]] => [nil, "Attempted to check equality of integer 1 with non-integer:\n\"a\""],
    **UNIONS.to_h { |name| [[name, [1], ["a"]], [nil, "Attempted to check equality of integer 1 with non-integer:\n\"a\""]] },
    ["UnionOfRange", 1, 2, ["a"]] => [nil, "Attempted to check if the value:\n\"a\"\nis in the integer interval 1..2"]
  }.freeze

  # Whether TLC refuses this for that reason. It is FALSE when TLC gives it a value, or another reason.
  def refusal(number, words, asked)
    words = "@!@!@STARTMSG #{number}:0 @!@!@\n#{words}\n@!@!@ENDMSG #{number} @!@!@" if number
    "AssertError(#{words.gsub("\\") { "\\\\" }.gsub('"') { "\\\"" }.gsub("\n") { "\\n" }.then { |text| "\"#{text}\"" }}, #{asked})"
  end

  # TLC's answers, by the place of each question. A step asks about its two states.
  def ask(java, questions, steps)
    states = steps.map { |before, after, holds| "(#{same(before)} /\\ #{same(after, "'")} /\\ PrintT(<<\"step\", Step(1) = #{written(holds)}>>) /\\ PrintT(<<\"kept\", #{kept(before, after)}>>))" }
    starts = steps.map { |before,| "(#{same(before)})" }.uniq
    write("Asked.tla", <<~TLA)
      ---- MODULE Asked ----
      EXTENDS Values, TLCExt
      #{questions.each_with_index.map { |question, at| "ASSUME PrintT(<<#{at}, #{question}>>)" }.join("\n")}
      Start == #{starts.join(" \\/ ")}
      Moves == #{states.join("\n  \\/ ")}
      ====
    TLA
    FileUtils.cp(FILES.map { |name| "#{SPECS}/#{name}.tla" }, @folder)
    config = write("Asked.cfg", "INIT Start\nNEXT Moves\nCHECK_DEADLOCK FALSE\nCONSTANTS\n  One = one\n  Two = two\n  Unknown = 0\n")
    result = TLA::TLC.new(java, tools: TLA::Tools.new(java, library: "#{SPECS}/pinky")).check(path("Asked.tla"), config:, timeout: 120)
    result.messages.others.filter_map { |line| line.match(/\A<<(\d+|"step"|"kept"), (TRUE|FALSE)>>\z/)&.captures }
  end

  # The two that Pinky leaves out are about the sailing alone, whatever `listed` is in Values. The third it evaluates.
  def kept(before, after)
    %w[KeptByLet KeptByLetAlone].each { |name| assert_raises(Evaluator::Unevaluated, name) { evaluate(name, before:, after:) } }
    same = Values.same?(before["sailing"], after["sailing"])
    assert_equal same, evaluate("KeptByName", before:, after:)
    "<<KeptByLet, KeptByLetAlone, KeptByName>> = <<#{([written(same)] * 3).join(", ")}>>"
  end

  def same(state, prime = "") = state.map { |name, value| "#{name}#{prime} = #{written(value)}" }.join(" /\\ ")

  def test_with_java_pinky_and_tlc_come_to_the_same
    java = real_java
    questions = calls.uniq.map { |name, *given| "#{call(name, given)} = #{written(evaluate(name, *given))}" }
    refused = REFUSED.map do |(name, *given), (number, words)|
      given = given.map { |one| one.is_a?(Array) ? set(*one) : one }
      assert_raises(Evaluator::Unevaluated, call(name, given)) { evaluate(name, *given) }
      refusal(number, words, call(name, given))
    end
    # Where the two differ, as RFC 0016 says: TLC's numbers end.
    assert_equal LARGEST + 1, evaluate("Plus", LARGEST, 1)
    over = refusal(2178, "Overflow when computing #{LARGEST}+1", "Plus(#{LARGEST}, 1)")
    # TLC has to see these: a run that says TRUE to anything would pass otherwise.
    wrong = ["Div(-7, 2) = -3", "Mod(-7, 2) = -1", refusal(2179, "The second argument of \\div is 0.", "Div(5, 1)")]
    asked = questions + refused + [over] + wrong
    said = ask(java, asked, steps)
    numbered = said.reject { |place, _| place.start_with?('"') }.to_h { |place, answer| [Integer(place), answer] }

    assert_operator questions.size, :>, 900
    assert_equal asked.each_index.to_a, numbered.keys.sort
    assert_equal wrong, asked.each_index.select { |at| numbered[at] == "FALSE" }.map { |at| asked[at] }
    assert_equal ["TRUE"], said.select { |place, _| place == '"step"' }.map(&:last).uniq
    assert_operator said.count { |place, _| place == '"step"' }, :>=, steps.size
    assert_equal [said.count { |place, _| place == '"step"' }, ["TRUE"]], said.select { |place, _| place == '"kept"' }.map(&:last).then { |all| [all.size, all.uniq] }
  end

  private

  def call(name, given) = given.empty? ? name : "#{name}(#{given.map { |one| written(one) }.join(", ")})"

  # Two states, and whether Pinky says that Step(1) leads from one to the other.
  def steps
    before = { "sailing" => map(1 => record(aboard: 1, capacity: 2), 2 => record(aboard: 0, capacity: 1)), "pass" => 0 }
    right = before.merge("sailing" => map(1 => record(aboard: 2, capacity: 2), 2 => record(aboard: 0, capacity: 1)))
    all = [[before, right], [before, before], [before, right.merge("pass" => 1)], [right, right], [before, right.merge("sailing" => map(1 => record(aboard: 2, capacity: 2)))]]
    all.map { |from, to| [from, to, evaluate("Step", 1, before: from, after: to)] }.tap { |found| assert_equal [true, false, false, false, false], found.map(&:last) }
  end
end
