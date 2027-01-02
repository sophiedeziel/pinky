# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# What pnk spec writes back of a spec, for its checks (#180): read again by SANY, it is the same expression, form by form. A mistake here
# would check something else than the spec.
class PrinterTest < Minitest::Test
  include Programs

  Printer = TLA::Design::Printer

  # Every form that Pinky reads, in one module.
  FORMS = <<~'TLA'
    ---- MODULE Forms ----
    EXTENDS Integers, TLC, Pinky
    CONSTANTS Ids, Most
    VARIABLES sailing, pass
    Numbers == /\ 1 + 2 * 3 - ((-4 \div 2) % 3) = 5
               /\ 1 < 2 /\ 2 > 1 /\ 1 <= 2 /\ 2 >= 1 /\ 1 /= 2
               /\ ~(1 = 2) \/ (TRUE => FALSE)
    Sets(s) == /\ s \in SUBSET Ids /\ s \notin {} /\ (s \ Ids) \cup (s \cap Ids) \subseteq Ids
               /\ 1..3 \subseteq Nat /\ -1 \in Int /\ "a" \in STRING
    Records == [name |-> "a\"b\\c\nd", aboard |-> 0]
    Kinds == [name: STRING, aboard: Nat]
    Fields(id) == sailing[id].aboard + Len(sailing[id].name)
    Changed(id) == [sailing EXCEPT ![id].aboard = @ + 1, ![id]["name"] = "x"]
    Functions == [i \in 1..3 |-> i * 2] @@ (4 :> 8) \in [1..4 -> Int]
    Choices(n) == /\ IF n > 0 THEN 1 ELSE 2
                  /\ CASE n = 1 -> 1 [] n = 2 -> 2 [] OTHER -> 3
    Bound == /\ \A id \in Ids : \E other \in Ids \ {id} : id /= other
             /\ \A i, j \in 1..2 : i + j > 0
    Lets(n) == LET twice(m) == m * 2
                   more == twice(n) + 1
               IN more + twice(more)
    Marked(n) == /\ full:: n > 0 /\ Blank("") /\ Sum(<<>>) = Count({}) /\ NotCompared("why", n) = NotFollowed("app.rb:1", n)
    Step == /\ sailing' = sailing /\ UNCHANGED pass /\ UNCHANGED <<sailing, pass>>
    Level == TLCGet("level") <= 5
    \* What binds in another way without parentheses.
    Mixed(n, s) == /\ 1 - (n - 2) = -(n - 3) /\ 1 - -n = 1 + n /\ ~ n \in s /\ SUBSET (s \cup s) = (SUBSET s) \cup {}
                   /\ 1 + (IF n > 0 THEN 1 ELSE 2) = (CASE n = 1 -> 2 [] n = 2 -> 3) /\ Records.name = "a\tb"
                   /\ \A id \in s : LET it == sailing[id] IN it.aboard >= 0 => it.aboard + 1 > 0
    Deep(id) == [sailing EXCEPT ![id].aboard = @ + 1, ![id] = [@ EXCEPT !.name = "b"]][id].aboard
    Init == sailing = <<>> /\ pass = <<>>
    Next == Step
    ====
  TLA

  def read(file, text)
    java = real_java
    TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: TLA::Tools.new(java, library: TLA::Tools::LIBRARY))).read(write(file, text))
  end

  # Without its lines and its labels, which say nothing of what it means. A /\ in a /\ is one list: the text has them on one line.
  def plain(expression)
    return plain(expression.parts.fetch(0)) if expression.form == :label

    parts = expression.parts.map { |part| plain(part) }
    joined = expression.form == :operator && ["/\\", "\\/"].include?(expression.value)
    parts = parts.flat_map { |part| part.form == :operator && part.value == expression.value ? part.parts : [part] } if joined
    expression.with(line: 0, place: nil, parts:,
                    definitions: expression.definitions.map { |one| one.with(line: 0, comment: "", body: plain(one.body)) })
  end

  def test_each_form_reads_back_the_same
    spec = read("spec/Forms.tla", FORMS)
    definitions = spec.root.definitions
    printer = Printer.new([])
    written = definitions.map do |one|
      locals = one.parameters.to_h { |name| [name, name] }
      "#{one.name}_again#{"(#{one.parameters.join(", ")})" unless one.parameters.empty?} == #{printer.write(one.body, Printer::ROOT, locals)}"
    end
    again = read("spec/Again.tla", "---- MODULE Again ----\nEXTENDS Forms\n#{written.join("\n")}\n====\n").root.definitions.to_h { |one| [one.name, one] }

    definitions.each { |one| assert_equal plain(one.body), plain(again.fetch("#{one.name}_again").body), one.name }
  end

  # Another module's names, as the spec sees them through its INSTANCE.
  def test_a_name_of_another_module_is_written_as_the_spec_sees_it
    with = { "pass" => made(:variable, "passes_pass"), "Most" => made(:number, 3) }
    scope = Printer::Scope.new(prefix: "Passes!", with:, outer: Printer::ROOT)
    call = made(:call, "UseRides_after", [made(:variable, "pass"), made(:constant, "Most")])

    assert_equal "Passes!UseRides_after(passes_pass, 3)", Printer.new([]).write(call, scope)
    # A local with a name that the module with the checks has already is renamed.
    bound = made(:exists, "Most", [made(:set, nil), made(:parameter, "Most")])
    assert_equal "(\\E Most_1 \\in {} : Most_1)", Printer.new(["Most"]).write(bound)
  end

  def made(form, value, parts = []) = TLA::Spec::Expression.new(form:, value:, parts:, definitions: [], line: 1)
end
