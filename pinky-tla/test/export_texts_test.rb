# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/half"

# One value is enough for a text only when every use of it is of a form that asks nothing. Any other form leaves two, also one that Texts
# doesn't name.
class ExportTextsTest < Minitest::Test
  include Half

  STORED = "Do@(id) == \\E t@ \\in S@ : v@' = v@ @@ (id :> [f@ |-> t@])"
  # Each with a constant S@ and a variable v@ of its own.
  ASKING = {
    "compared" => "Do@(id) == \\E t@ \\in S@ : t@ = \"a\"",
    "its length" => "Do@(id) == \\E t@ \\in S@ : Len(t@) > 1",
    "an @ in EXCEPT" => "#{STORED}\nUp@(id) == v@' = [v@ EXCEPT ![id].f@ = IF @ = \"a\" THEN \"b\" ELSE @]",
    "a set of records with few texts" => "#{STORED}\nRec@ == [f@ : {\"a\"}]\nInv@ == \\A i@ \\in DOMAIN v@ : v@[i@] \\in Rec@",
    "a LET with a parameter" => "Do@(id) == \\E t@ \\in S@ : LET Same@(p@) == p@ = \"a\" IN Same@(t@)",
    "a key" => "Do@(id) == \\E t@ \\in S@ : v@' = v@ @@ (t@ :> 1)\nInv@ == \\A k@ \\in DOMAIN v@ : k@ = \"a\"",
    "the keys of a function" => "Do@(id) == v@' = [t@ \\in S@ |-> 1]\nInv@ == \\A k@ \\in DOMAIN v@ : k@ = \"a\"",
    "a record from a set" => "Do@(id) == \\E r@ \\in [f@ : S@] : v@' = v@ @@ (id :> r@)\nInv@ == \\A i@ \\in DOMAIN v@ : v@[i@].f@ = \"a\"",
    "a definition with __2" => "Has@(q@__2) == q@__2 = \"a\"\nDo@(id) == \\E t@ \\in S@ : Has@(t@)",
    "CASE" => "Do@(id) == \\E t@ \\in S@ : v@' = CASE t@ = \"a\" -> 1 [] OTHER -> 2",
    "IF" => "Do@(id) == \\E t@ \\in S@ : v@' = IF t@ = \"a\" THEN 1 ELSE 2",
    "\\notin" => "Do@(id) == \\E t@ \\in S@ : t@ \\notin {\"a\"}",
    "\\cap" => "Do@(id) == \\E t@ \\in S@ \\cap {\"a\"} : v@' = t@",
    "\\" => "Do@(id) == \\E t@ \\in S@ \\ {\"a\"} : v@' = t@",
    "ASSUME" => "Do@(id) == v@' = 1\nASSUME \"b\" \\in S@",
    "a rule about steps" => "Do@(id) == \\E t@ \\in S@ : v@' = t@\nStep@ == [][v@' = v@]_v@"
  }.freeze
  # These only store it, too.
  STORING = {
    "stored" => STORED,
    "stored through a LET with a parameter" => "Do@(id) == \\E t@ \\in S@ : LET Keep@(p@) == p@ IN v@' = v@ @@ (id :> [f@ |-> Keep@(t@)])",
    "stored from a set of records" => "Do@(id) == \\E r@ \\in [f@ : S@] : v@' = v@ @@ (id :> r@)"
  }.freeze
  FORMS = { **STORING, **ASKING }.freeze

  def test_which_forms_ask_nothing
    spec = read("Forms", "EXTENDS Integers, Sequences, TLC\nCONSTANTS #{each("S")}\nVARIABLES #{each("v")}\n" + FORMS.values.each_with_index.map { |form, at| form.gsub("@(", "#{at}(").gsub(/(?<=[A-Za-z])@/, at.to_s) }.join("\n"))
    one = FORMS.keys.each_with_index.select { |_, at| TLA::Export::Texts.new(alone(spec, at), []).unread?("S#{at}") }.map(&:first)

    assert_equal STORING.keys, one
  end

  # Only the WITH says that the two variables are one.
  def test_a_record_of_another_spec_that_is_compared_whole
    theirs = "Theirs == INSTANCE Theirs WITH S <- Theirs_S, v <- theirs_v\nGo(id) == Theirs!Do(id)\n"
    write("spec/Theirs.tla", "---- MODULE Theirs ----\nEXTENDS TLC\nCONSTANT S\nVARIABLE v\nDo(id) == \\E t \\in S : v' = v @@ (id :> [f |-> t])\n====\n")
    head = "CONSTANT Theirs_S\nVARIABLE theirs_v\n#{theirs}"

    assert TLA::Export::Texts.new(read("Mine", head), []).unread?("Theirs_S")
    refute TLA::Export::Texts.new(read("Mine", "#{head}Inv == \\A i, j \\in DOMAIN theirs_v : theirs_v[i] = theirs_v[j]"), []).unread?("Theirs_S")
  end

  # Nobody can follow the guards of these two, and only the second one is given the salt.
  def test_two_operations_of_one_name
    source = %w[holder salt].each_with_index.map do |field, at|
      <<~RUBY
        module Two#{at}
          extend Pinky::BoundedContext
          exposes :check_it
          def self.hard?(text) = [text].max_by(&:hash) == text
          class Made < Pinky::Event; end
          class Thing < Pinky::Aggregate
            evolve { creates(Made) { |_event| new } }
          end
          class CheckIt < Pinky::Operation
            creates Thing
            emits Made
            input { field :holder, String; field :salt, String }
            requires("it is right", refusal: :wrong, next: "Ask.") { |input|
              Two#{at}.hard?(input.#{field})
            }
            def decide(_input) = [Made.new]
          end
        end
      RUBY
    end
    modules = app(source.join)
    source.each_with_index { |text, at| write("app/two#{at}.rb", text) } # A guard's block is read from its file.
    text = "EXTENDS Pinky\nCONSTANTS S, Other\nCheckIt_allowed(holder, salt, more) == NotFollowed(\"a\", TRUE)\nTwo1_CheckIt_allowed(holder, salt, more) == NotFollowed(\"b\", TRUE)\n" \
           "Do == \\E t \\in S, one \\in Other : Two1_CheckIt_allowed(\"a\", t, one)"
    texts = TLA::Export::Texts.new(read("Two", text), modules)

    assert_equal [false, true], [texts.unread?("S"), texts.unread?("Other")]
  end

  private

  def each(name) = FORMS.size.times.map { |at| "#{name}#{at}" }.join(", ")

  def read(name, text)
    TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java))).read(write("spec/#{name}.tla", "---- MODULE #{name} ----\n#{text}\n====\n"))
  end

  # The spec with one form only: one that leaves two for every text would answer for the others.
  def alone(spec, at)
    unit = spec.root
    mine = unit.with(definitions: unit.definitions.select { |one| one.name[/\d+\z/] == at.to_s }, assumptions: unit.assumptions.select { |one| one.body.parts.any? { |part| part.value == "S#{at}" } })
    refute_empty mine.definitions
    spec.with(modules: { spec.name => mine })
  end
end
