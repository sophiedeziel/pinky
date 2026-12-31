# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# Pinky's own TLA+ module, with which pnk spec checks a spec: each word means in TLC what it means in Ruby and to Pinky's evaluator
# (RFC 0016, "The part of TLA+ that Pinky reads", #135). TLC checks that each answer is the one that Ruby gives.
class PinkyModuleTest < Minitest::Test
  include Programs

  # Every character that [[:space:]] matches, but a vertical tab and a form feed, which SANY can't hand over in a spec, and some that
  # look like spaces and aren't.
  SPACES = [*Pinky::Internal::Spaces::ALL - ["\v", "\f"]].freeze
  OTHERS = ["", "a", " a ", "\u200B", "\uFEFF", "\u180E", "  \u3000", "\u00A0x", "x\u2003"].freeze

  def text(value) = "\"#{value.gsub("\\", "\\\\\\\\").gsub("\"", "\\\"").gsub("\t", "\\t").gsub("\n", "\\n").gsub("\r", "\\r")}\""

  def check(rule)
    spec = write("Words.tla", <<~TLA)
      ---- MODULE Words ----
      EXTENDS Integers, TLC, Pinky
      VARIABLE x
      Init == x = 0
      Next == UNCHANGED x
      Same == x = 0 /\\ (#{rule})
      ====
    TLA
    config = write("Words.cfg", "INIT Init\nNEXT Next\nINVARIANT Same\n")
    java = real_java
    TLA::TLC.new(java, tools: TLA::Tools.new(java, library: TLA::Design::LIBRARY)).check(spec, config:, timeout: 120)
  end

  def test_blank_is_the_meaning_of_ruby
    texts = [*SPACES, *SPACES.map { |one| one * 2 }, *OTHERS]
    blank = texts.select { |one| one.strip.match?(Pinky::Internal::Spaces::ONLY) }

    assert_equal SPACES.size * 2 + 2, blank.size # every space, two of each, the empty text and "  \u3000"
    assert_predicate check("\\A t \\in {#{texts.map { |one| text(one) }.join(", ")}} : Blank(t) = (t \\in {#{blank.map { |one| text(one) }.join(", ")}})"), :pass?
    # Its twin: TLC does see a wrong answer.
    refute_predicate check("Blank(#{text("\u200B")})"), :pass?
  end

  def test_sum_count_and_the_marks
    assert_predicate check('Sum([a |-> 2, b |-> 5]) = 7 /\ Sum(<<>>) = 0 /\ Sum(<<3, 3>>) = 6 /\ Count({}) = 0 /\ Count({1, 2, 3}) = 3 /\ ' \
                           'NotCompared("a reason", 4) = 4 /\ NotFollowed("app/crossings.rb:3", TRUE)'), :pass?
    refute_predicate check("Sum(<<3, 3>>) = 3"), :pass?
  end
end
