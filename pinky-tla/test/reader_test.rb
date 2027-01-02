# frozen_string_literal: true

require "minitest/autorun"
require "zlib"
require "pinky/internal/proof"
require_relative "support/reading"

# Reading a spec into plain data. What SANY gave for support/specs/Forms.tla is read from a file, and SANY's answer to
# test_with_java_sany_gives_what_was_recorded has to be the same: `rake recorded` asks the real one.
class ReaderTest < Minitest::Test
  include Reading

  # Each definition of Forms.tla, as `written` writes it. In TLA+, - binds before +.
  FORMS = {
    "Arithmetic" => "(+ a (- b (% (\\div (* 2 a) 3) 4)))", "Negative" => "(- 1)", "Large" => "(- (* 67108864 134217728) 1)",
    "Comparisons" => "(\\/ (\\/ (\\/ (\\/ (\\/ (= a b) (/= a b)) (< a b)) (> a b)) (<= a b)) (>= a b))",
    "Logic" => "(=> (~ a) (/\\ a b))", "List" => "(/\\ a (\\/ b (TRUE) (FALSE)))",
    "Labels" => "(/\\ (label invalid_input (\\in passengers (.. 1 500))) (label full__2 (<= passengers (field capacity (apply sailing sailing_id)))))",
    "Every" => "(all a (set 1 2) (all b (set 1 2) (all c (set) (= a b))))", "Some" => "(exists a SailingIds (\\notin a (DOMAIN sailing)))",
    "If" => "(if a 1 2)", "Case" => '(case (= a 1) "one" (= a 2) "two" "more")', "Case_without_other" => '(case (= a 1) "one")',
    "Case_of_a_text" => '(case "$Other" 1)', "Let" => "(let twice(b)=(+ b b) four()=(call twice 2) (+ (call twice (call four)) a))",
    "Sets" => "(\\subseteq (\\cup (\\ s t) (\\cap s t)) (SUBSET s))",
    "Types" => "(record_set [capacity aboard name] (.. 1 500) (Nat) (STRING))", "Record" => "(record [capacity aboard] 2 0)", "Empty" => "(tuple)",
    "Create" => "(@@ sailing (:> id (call Record)))", "Function" => "(function id s 0)", "Functions" => "(functions s (call Types))",
    "Except" => '(except sailing (change (+ (at) 1) id "aboard") (change 5 id "capacity"))',
    "Step" => "(/\\ (= sailing' (call Except id)) (unchanged passes_pass))", "Same" => "(unchanged (tuple sailing passes_pass))",
    "Text" => "(/\\ (/\\ (= a #{"é 🚢 \"q\" \\ \t <&>]]>".inspect}) (> (Len a) 0)) (Blank a))",
    "Marked" => '(/\\ (NotCompared "a list kept in a text" a) (NotFollowed "board.rb:12" (TRUE)))',
    "Totals" => "(+ (Sum (function id s 1)) (Count s))",
    "Part" => "(= passes_pass' (call Passes!UseRides_after passes_pass id 1))", "Required" => "(call CrewSeat)",
    "Within_steps" => '(<= (TLCGet "level") 5)', "vars" => "(tuple sailing passes_pass)",
    "Fairness" => "(/\\ (weak_fairness (call vars) (call Same)) (strong_fairness (call vars) (call Same)))",
    "Spec" => "(/\\ (/\\ (call Required) (always (call Same) (call vars))) (call Fairness))", "Ends" => "(all id SailingIds (eventually (\\in id (DOMAIN sailing))))",
    "Leads" => "(all id SailingIds (leads_to (\\in id (DOMAIN sailing)) (= sailing (tuple))))", "Often" => "(infinitely_often (= sailing (tuple)))",
    "Settles" => "(eventually_always (= sailing (tuple)))", "Stops" => "(eventually (always (call Same) (call vars)))"
  }.freeze

  def test_each_form_of_the_rfc_is_read
    assert_equal(FORMS, recorded.root.definitions.to_h { |one| [one.name, written(one.body)] })
  end

  def test_what_a_module_declares_is_read
    root = recorded.root

    assert_equal %w[Forms FormsPasses FormsRequirements], recorded.modules.keys.sort
    assert_equal %w[Integers Pinky Sequences TLC], root.extends.sort
    assert_equal({ "SailingIds" => 4, "Board_passengers" => 4 }, root.constants)
    assert_equal({ "sailing" => 5, "passes_pass" => 5 }, root.variables)
    assert_equal [[nil, 6, "(\\subseteq Board_passengers (Int))"], ["Apart", 7, '(= (\\cap SailingIds (set "none")) (set))']],
                 root.assumptions.map { |one| [one.name, one.line, written(one.body)] }
    assert_equal [["Passes", "FormsPasses", { "pass" => "passes_pass", "SailingIds" => "SailingIds" }], [nil, "FormsRequirements", { "sailing" => "sailing" }]],
                 root.instances.map { |one| [one.name, one.of, one.with.transform_values { |value| written(value) }] }
    assert_equal ["(always (all id (DOMAIN sailing) (= (apply sailing' id) (apply sailing id))) sailing)"],
                 recorded.modules["FormsRequirements"].definitions.drop(1).map { |one| written(one.body) }
  end

  def test_a_definition_has_its_line_its_parameters_and_its_comment
    labels = definition(recorded, "Labels")

    assert_equal [23, %w[sailing_id passengers], "The first comment.\nThe second."], [labels.line, labels.parameters, labels.comment]
    assert_equal [24, 25], labels.body.parts.map(&:line)
    assert_equal "A boxed one.", definition(recorded, "Every").comment
    assert_equal "", definition(recorded, "Some").comment
  end

  # To record it again, after a new version of SANY: RECORD=1.
  def test_with_java_sany_gives_what_was_recorded
    java = real_java
    sany = TLA::SANY.new(java, tools: TLA::Tools.new(java, library: "#{SPECS}/pinky"))
    if ENV["RECORD"]
      xml = sany.xml("#{SPECS}/Forms.tla")
      # With no time in it, so that the same XML makes the same file.
      Zlib::GzipWriter.open(RECORDED) do |file|
        file.mtime = 1
        file.write(xml)
      end
      Reading.forget
    end

    assert_equal read_recorded, TLA::Reader.new(java, sany:).read("#{SPECS}/Forms.tla")
  end

  # What it says of each, and a line of TLA+ that SANY accepts. The twins are in Forms.tla.
  OUTSIDE = {
    "CHOOSE" => "CHOOSE a \\in {1} : TRUE", "\\A without a set" => "\\A a : a = 1", "\\E without a set" => "\\E a : a = 1",
    "a set with a condition, {x \\in S : …}" => "{a \\in {1} : a > 0}", "a set made from another, {… : x \\in S}" => "{a + 1 : a \\in {1}}",
    "\\X" => "{1} \\X {2}", "UNION" => "UNION {{1}}", "<=>" => "TRUE <=> FALSE", "BOOLEAN" => "BOOLEAN", "ENABLED" => "ENABLED (x' = 1)",
    "<<A>>_v" => "<><<x' = 1>>_x", "[] before anything but [A]_v or <>" => "[](x = 1)", "\\AA" => "\\AA q : q = 1",
    "a tuple of anything but variables" => "<<1, 2>>", "<<a, b>> \\in S, which binds two names at once" => "\\A <<a, b>> \\in {} : a = b",
    "a function of more than one value" => "[a \\in {1}, b \\in {2} |-> a]", "a number that isn't whole" => "1.5", "^" => "2^3",
    "Append" => "Append(<<>>, x)", "Cardinality: write Count, which comes with Pinky" => "Cardinality({1})", "PrintT" => "PrintT(x)", "TLCSet" => "TLCSet(1, x)", "TLCGet of anything but \"level\"" => 'TLCGet("generated")',
    "' after anything but a variable" => "(x + 1)'", "UNCHANGED of anything but variables" => "UNCHANGED (x + 1)",
    "a label with parameters" => "\\E a \\in {1} : one(a):: a = 1", "a definition f[x \\in S] == …" => "LET f[a \\in {1}] == a IN f[1]",
    "INSTANCE inside a LET" => "LET Q == INSTANCE Other IN Q!One"
  }.freeze

  def test_with_java_each_form_outside_the_part_is_refused_with_its_line
    java = real_java
    write("Other.tla", "---- MODULE Other ----\nOne == 1\n====\n")
    OUTSIDE.each_slice(10) do |forms|
      message = assert_no_answer(/Pinky doesn't read this part of TLA\+/) { read(java, forms.each_with_index.map { |(_, text), i| "D#{i} == #{text}" }.join("\n")) }

      assert_equal forms.each_with_index.map { |(name, _), i| "  #{path("Ferry.tla")}:#{i + 4}: #{name}" }, message.lines(chomp: true)[1..-2]
    end
  end

  def test_with_java_each_declaration_outside_the_part_is_refused_with_its_line
    java = real_java
    write("Other.tla", "---- MODULE Other ----\nOne == 1\n====\n")
    body = <<~'TLA'
      RECURSIVE R(_)
      R(n) == IF n = 0 THEN 0 ELSE R(n - 1)
      LOCAL A == 1
      THEOREM 1 = 1
      Q(a) == INSTANCE Other
      O(Op(_)) == Op(1)
      a ++ b == a
      CONSTANT C(_)
      P == Q(1)!One /\ B!1
    TLA
    names = { 5 => "RECURSIVE", 6 => "LOCAL", 7 => "THEOREM", 8 => "INSTANCE with parameters", 9 => "a parameter that is an operator, such as Op(_)",
              10 => "a definition of the operator ++", 11 => "a constant with parameters", 12 => "a name for a part of a definition, such as A!1" }
    message = assert_no_answer(/Pinky doesn't read/) { read(java, body, start: "EXTENDS Integers\nB == TRUE /\\ FALSE") }
    assert_equal names.map { |line, name| "  #{path("Ferry.tla")}:#{line}: #{name}" }, message.lines(chomp: true)[1..-2]

    assert_no_answer(/Ferry\.tla:5: a module inside another one$/) { read(java, "\n---- MODULE Inner ----\nIn == 1\n====") }
  end

  # The mistake is in another file than the one asked for.
  def test_with_java_a_form_in_a_module_that_it_uses_is_refused_there
    java = real_java
    write("Other.tla", "---- MODULE Other ----\nOne == 1\nTwo == CHOOSE a \\in {1} : TRUE\n====\n")

    assert_no_answer(%r{/Other\.tla:3: CHOOSE$}) { read(java, "A == 1", start: "EXTENDS Other") }
    assert_no_answer(%r{/Other\.tla:3: CHOOSE$}) { read(java, "O == INSTANCE Other\nA == O!One") }
  end

  # Its own + isn't the + that Pinky compares with Ruby's.
  def test_with_java_an_operator_that_the_spec_defines_is_not_taken_for_the_standard_one
    java = real_java

    assert_no_answer(/Ferry\.tla:4: a definition of the operator \+/) { read(java, "a + b == 7\nA == 1 + 2", start: "\nVARIABLE x") }
    assert_equal "(+ 1 2)", written(definition(read(java, "A == 1 + 2"), "A").body)
  end

  def test_with_java_a_module_in_the_folder_of_pinkys_is_read_there
    java = real_java
    write("theirs/Shared.tla", "---- MODULE Shared ----\nOne == 1\n====\n")
    write("theirs/Wrong.tla", "---- MODULE Wrong ----\nOne == 1.5\n====\n")
    reader = TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: TLA::Tools.new(java, library: path("theirs"))))
    spec = ->(uses) { write("own/Ferry.tla", "---- MODULE Ferry ----\nEXTENDS #{uses}\nA == One\n====\n") }

    assert_equal %w[Ferry Shared], reader.read(spec.call("Shared")).modules.keys.sort
    assert_no_answer(%r{theirs/Wrong\.tla:2: a number that isn't whole}) { reader.read(spec.call("Wrong")) }
  end

  # SANY has read it, and it is gone.
  def test_a_module_without_a_file_is_no_answer
    FileUtils.cp("#{SPECS}/Forms.tla", @folder)

    assert_no_answer(/no file for the module Forms(Passes|Requirements)/) { TLA::Reader.new(pretend("gunzip -c #{RECORDED.inspect}")).read(path("Forms.tla")) }
  end

  # A person writes the requirements first, so a spec without the line is read, and says so.
  def test_a_requirements_file_that_the_spec_does_not_use_is_noted
    reader = TLA::Reader.new(real_java)
    spec = ->(line) { write("Ferry.tla", "---- MODULE Ferry ----\nVARIABLE sailing\n#{line}\n====\n") }
    left_out = ->(line) { reader.read(spec.call(line)).left_out }
    assert_empty left_out.call("")

    write("FerryRequirements.tla", "---- MODULE FerryRequirements ----\nVARIABLE sailing\nEmpty == sailing = <<>>\n====\n")
    assert_equal ["Ferry"], left_out.call("")
    ["INSTANCE FerryRequirements", "Needs == INSTANCE FerryRequirements"].each { |line| assert_empty left_out.call(line) }
    write("Ferry.tla", "---- MODULE Ferry ----\nEXTENDS FerryRequirements\n====\n")
    assert_empty reader.read(path("Ferry.tla")).left_out, "EXTENDS reads it too"

    # Those of a spec that it uses are left out just the same.
    write("Crew.tla", "---- MODULE Crew ----\nVARIABLE sailing\nReady == sailing = 1\n====\n")
    write("CrewRequirements.tla", "---- MODULE CrewRequirements ----\nVARIABLE sailing\n====\n")
    assert_equal ["Crew"], left_out.call("INSTANCE FerryRequirements\nCrew == INSTANCE Crew")
  end

  # SANY's part is the recorded one, which has the two assumptions of Forms.tla. Its file here has them, and then a third.
  def test_an_assumption_that_is_in_the_file_and_not_in_what_sany_gave_is_no_answer
    FileUtils.cp(Dir["#{SPECS}/Forms*.tla"], @folder)
    reader = TLA::Reader.new(pretend("gunzip -c #{RECORDED.inspect}"))
    assert_equal 2, reader.read(path("Forms.tla")).root.assumptions.size

    write("Forms.tla", File.read(path("Forms.tla")).sub(/^={4,}/) { |ending| "ASSUME 1 = 2\n#{ending}" })
    assert_no_answer(/other assumptions than in Forms\.tla/) { reader.read(path("Forms.tla")) }
  end

  def test_with_java_a_file_that_is_not_utf8_is_refused_with_its_line
    java = real_java

    assert_no_answer(/Ferry\.tla:4 isn't UTF-8/) { read(java, "A == \"\xE9\"") }
    assert_equal '"é"', written(definition(read(java, 'A == "é"'), "A").body)
  end

  def test_with_java_a_path_with_spaces_and_accents_is_read
    java = real_java
    FileUtils.mkdir_p(path("été à Québec/spec"))
    FileUtils.cp(["#{SPECS}/FormsRequirements.tla"], path("été à Québec/spec"))

    assert_equal %w[CrewSeat Final], TLA::Reader.new(java).read(path("été à Québec/spec/FormsRequirements.tla")).root.definitions.map(&:name)
  end

  def test_xml_that_is_not_as_expected_is_no_answer
    assert_no_answer(/couldn't be read: the end of b is inside a\./) { TLA::Reader.new(pretend("echo '<a></b></modules>'")).read("#{SPECS}/Forms.tla") }
    assert_no_answer(/isn't what Pinky expects: no context in modules/) { TLA::Reader.new(pretend("echo '<modules></modules>'")).read("#{SPECS}/Forms.tla") }
  end

  # A module whose rule is proved: the total is never negative.
  TALLY = <<~'RUBY'
    module Tally
      extend Pinky::BoundedContext
      class Opened < Pinky::Event; end
      class Added < Pinky::Event
        field :amount, Integer
      end
      class Total < Pinky::Aggregate
        field :sum, Integer
        invariant("the total is never negative") { |total| total.sum >= 0 }
        evolve do
          creates(Opened) { |_| new(sum: 0) }
          on(Added) { |total, event| total.with(sum: total.sum + event.amount) }
        end
      end
      class Open < Pinky::Operation
        creates Total
        emits Opened
        def decide(_input) = [Opened.new]
      end
      class Add < Pinky::Operation
        changes Total
        emits Added
        input { field :amount, Integer, min: 1 }
        def decide(_total, input) = [Added.new(amount: input.amount)]
      end
      exposes :open, :add
    end
  RUBY

  def proved = Pinky::Internal::Proof.run(Tally).claims.map(&:proved?)

  def test_a_proof_gives_the_same_after_a_spec_was_read
    Object.class_eval(TALLY) unless defined?(Tally)
    before = proved
    # A later read of the same spec gives the same as the first.
    assert_equal recorded, read_recorded

    assert_equal [true], before.uniq
    assert_equal before, proved
    refute defined?(REXML), "Ruby's XML library is loaded here"
  end

  # Why the XML isn't read with Ruby's own XML library, and what the test above would show if it were.
  def test_nothing_is_proved_where_rubys_xml_library_is_loaded
    script = write("both.rb", "require 'pinky-tla'\nrequire 'pinky/internal/proof'\nrequire 'rexml/document'\n#{TALLY}\n" \
                              "print Pinky::Internal::Proof.run(Tally).claims.map(&:proved?).uniq")
    done = TLA::Command.run(RbConfig.ruby, *$LOAD_PATH.grep(/pinky/).map { |folder| "-I#{folder}" }, script, timeout: 120)

    assert_equal "[false]", done.out, done.err
  end
end
