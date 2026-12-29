# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/reading"

# The names and the assumptions of a spec, where SANY's XML doesn't tell all. In a file of its own, so that it runs beside
# ReaderTest: each spec starts Java twice.
class ReaderNamesTest < Minitest::Test
  include Reading

  # The modules that the tests of names use.
  def modules
    { "A" => "Limit == 9", "B" => "Limit == 0", "C" => "EXTENDS A, Integers", "P" => "Named == INSTANCE A",
      "Rule" => "EXTENDS Integers\nVARIABLE x\nOne == x = 1" }.each { |name, body| write("#{name}.tla", "---- MODULE #{name} ----\n#{body}\n====\n") }
  end

  # SANY takes one of the two by their order, and its XML doesn't say so.
  def test_with_java_a_name_with_two_definitions_is_refused_with_its_line
    java = real_java
    modules
    # With the place of both, in SANY's words. For EXTENDS and INSTANCE, that is where each one is defined.
    { "EXTENDS A, B" => ["Limit", "2 A", "2 B"], "EXTENDS C, B" => ["Limit", "2 A", "2 B"], "EXTENDS A\nINSTANCE B" => ["Limit", "2 A", "2 B"],
      "INSTANCE A\nINSTANCE B" => ["Limit", "2 A", "2 B"], "Limit == 5\nINSTANCE A" => ["Limit", "2 Ferry", "2 A"],
      "EXTENDS P\nNamed == INSTANCE B" => ["Named!Limit", "2 P", "3 Ferry"], "EXTENDS P\nNamed == INSTANCE A" => ["Named", "2 P", "3 Ferry"],
      "Q == INSTANCE A\nQ == INSTANCE B" => ["Q!Limit", "2 Ferry", "3 Ferry"],
      "VARIABLES y, z\nINSTANCE Rule WITH x <- y\nINSTANCE Rule WITH x <- z" => ["One", "3 Ferry", "4 Ferry"] }.each do |start, (name, *places)|
      message = assert_no_answer(/One name has two definitions in .*Ferry\.tla/) { read(java, "D == 1", start:) }
      assert_match(/#{name}\b/, message)
      places.map(&:split).each { |line, unit| assert_match(/line #{line}, col \d+ of module #{unit}\b/, message) }
    end
    # SANY itself refuses these.
    ["INSTANCE A\nLimit == 5", "VARIABLE Limit\nINSTANCE A", "INSTANCE A\nCONSTANT Limit", "EXTENDS P\nVARIABLE Named"].each do |start|
      assert_no_answer(/SANY can't read/) { read(java, "D == 1", start:) }
    end
  end

  def test_with_java_a_name_with_one_definition_is_read_whatever_its_way
    java = real_java
    modules

    ["EXTENDS A, C, Integers, Naturals, Sequences, FiniteSets, TLC", "INSTANCE A", "EXTENDS A\nINSTANCE A", "A1 == INSTANCE A\nB1 == INSTANCE B",
     "EXTENDS Integers\nVARIABLE x\nINSTANCE Rule", "VARIABLES x, z\nINSTANCE Rule\nZ == INSTANCE Rule WITH x <- z"].each do |start|
      assert_equal "1", written(definition(read(java, "D == 1", start:), "D").body)
    end
  end

  # TLC stops at a false ASSUME or ASSUMPTION, and says nothing of a false AXIOM.
  def test_with_java_an_axiom_is_refused_with_its_line
    java = real_java
    body = <<~'TLA'
      ASSUME 0 = 0
      AXIOM Named == 1 = 1
      A == 1 AXIOM 2 = 2
      (* a (* nested *) comment 🚢 *) AXIOM 3 = 3
      ASSUMPTION
        4 = 4
    TLA
    message = assert_no_answer(/Pinky doesn't read/) { read(java, body) }
    assert_equal [5, 6, 7].map { |line| "  #{path("Ferry.tla")}:#{line}: AXIOM, which TLC never checks: write ASSUME" }, message.lines(chomp: true)[1..-2]

    write("Other.tla", "---- MODULE Other ----\n\nAXIOM 1 = 2\n====\n")
    assert_no_answer(%r{/Other\.tla:3: AXIOM}) { read(java, "A == 1", start: "EXTENDS Other") }
    assert_no_answer(%r{/Other\.tla:3: AXIOM}) { read(java, "A == 1", start: "O == INSTANCE Other") }
  end

  def test_with_java_the_word_axiom_elsewhere_is_read
    java = real_java
    body = <<~'TLA'
      \* AXIOM 1 = 1
      ASSUME (* AXIOM (* AXIOM *) AXIOM *) 1 = 1 \* AXIOM "
      A == "AXIOM \" AXIOM (*"
      AXIOMS == 2
      ASSUMPTION Named == 2 = 2
    TLA
    write("Ferry.tla", "An AXIOM (* before.\n---- MODULE Ferry ----\nEXTENDS Integers\n#{body}\n====\nAXIOM 1 = 2\n")

    assert_equal [[nil, 5], ["Named", 8]], TLA::Reader.new(java).read(path("Ferry.tla")).root.assumptions.map { |one| [one.name, one.line] }
  end
end
