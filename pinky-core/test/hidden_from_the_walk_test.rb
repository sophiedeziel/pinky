# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"

# Code that gets an answer about an unknown value past the prover (#337): a method of Ruby's own that answers "no" without
# asking, under another name or copied, and a change to Integer or String that is gone again before anything looks.
#
# Each case runs in a process of its own, once as plain Ruby without the prover, and once as the prover follows it.
class HiddenFromTheWalkTest < Minitest::Test
  LIB = File.expand_path("../lib", __dir__)
  COMPILED = "def run(source) = RubyVM::InstructionSequence.compile(source).eval\n"
  FOLLOWS = <<~'RUBY'
    require "pinky/internal/proof"
    include Pinky::Internal::Prover
    outcomes = Exploration.paths(:n, :length, :characters) { |n, length, characters| follow(n, SymbolicText.new(length, characters)) }.map(&:outcome)
    puts outcomes.map { |one| one.respond_to?(:reason) ? one.reason : one.respond_to?(:value) ? "followed" : one.error.inspect }.uniq
  RUBY
  # `text` and `n` are the unknown values, and `answers` what plain Ruby gives for "ab" and "x", 4099 and 3.
  SILENT = {
    "an alias in a subclass" => ["class Code < String; alias same? eql?; end", 'Code.new("ab").same?(text)'],
    "an alias of an alias" => ["class Code < String; alias a eql?; alias same? a; end", 'Code.new("ab").same?(text)'],
    "an alias of equal?" => ["class Code < String; alias same? equal?; end\nAB = Code.new('ab')", "AB.same?(text)", [false]],
    "a copy under its own name" => ["class Code < String; define_method(:eql?, String.instance_method(:eql?)); end", 'Code.new("ab").eql?(text)'],
    "a copy in what a subclass includes" => ["module Same; define_method(:same?, Kernel.instance_method(:eql?)); end\nclass Code < String; include Same; end",
                                              'Code.new("ab").same?(text)', [false]],
    "a private alias on Integer itself" => ["class Integer; alias same? eql?; private :same?; end", "4099.send(:same?, n)"],
    "an alias on one object" => ["AB = +'ab'\nAB.singleton_class.send(:alias_method, :same?, :eql?)", "AB.same?(text)"],
    "a copy on one object" => ["AB = +'ab'\nAB.define_singleton_method(:same?, AB.method(:eql?))", "AB.same?(text)"],
    "one unbound and bound again" => ["AB = +'ab'\nAB.define_singleton_method(:same?, String.instance_method(:eql?).bind(AB))", "AB.same?(text)"],
    "a copy of a Method that lived long, and was dropped" =>
      ["AB = +'ab'\nKEPT = [AB.method(:eql?)]\n5.times { GC.start }\nAB.define_singleton_method(:same?, KEPT[0])\nKEPT.clear", "AB.same?(text)"],
    "one that C calls" => ["class Code < String; alias same? eql?; end", '[Code.new("ab"), text].inject(:same?)'],
    "one that an Array calls" => ["class Code < String; define_method(:eql?, String.instance_method(:eql?)); end", '[Code.new("ab")].eql?([text])'],
    "one in a Fiber" => ["class Code < String; alias same? eql?; end", 'Fiber.new { Code.new("ab").same?(text) }.resume'],
    "one that super calls" => ["class Code < String; alias same? eql?; end\nclass Sub < Code; def same?(other) = super; end", 'Sub.new("ab").same?(text)'],
    "=== of a mixed-in module" => ["module Marked; class << self; alias is? ===; end; end\nclass String; include Marked; end", "Marked.is?(text)", [true]],
    "=== of one mixed into Integer" => ["module Marked; class << self; alias is? ===; end; end\nclass Integer; include Marked; end", "Marked.is?(n)", [true]],
    "=== of a mixed-in module, kept" => ["module Marked; end\nclass String; include Marked; end\nIS = Marked.method(:===)", "IS.call(text)", [true]],
    "== of any object" => ["class Integer; define_method(:same?, BasicObject.instance_method(:==)); end", "4099.same?(n)"],
    "== of any object, through super" =>
      ["class Same < String; define_method(:==, BasicObject.instance_method(:==)); end\nclass Code < Same; def ==(other) = super; end\nAB = Code.new('ab')",
       "AB == text", [false]],
    "== of any object, under a prepended one" =>
      ["class Code < String; define_method(:==, BasicObject.instance_method(:==)); prepend(Module.new { def ==(other) = super }); end\nAB = Code.new('ab')", "AB == text", [false]],
    "equal? of an id" => ["class Pinky::Id; alias one? equal?; end\nID = Pinky::Internal.id(Pinky::Aggregate, 1)", "ID.one?(ID) && n == 4099"]
  }.freeze
  CHANGES = {
    refine: "run('m = Module.new { refine(Integer) { def abs = self == 4099 ? -1 : 5 } }; using m; proc { |n| n.abs }').call(n)",
    method_added: "run('class Integer; alias kept abs; def abs = self == 4099 ? -1 : 5; end'); " \
                  "n.abs.tap { run('class Integer; alias abs kept; remove_method :kept; end') }",
    include: "Integer.include($mixed ||= Module.new { def odd = self == 4099 ? -1 : 5 }); n.odd",
    prepend: "Integer.prepend($mixed ||= Module.new { def abs = self == 4099 ? -1 : 5 }); n.abs",
    extend: "String.extend(Module.new); n == 3",
    singleton_method_added: "Integer.define_singleton_method(:zork) { 1 }; n == 3"
  }.freeze
  # What is there before the code runs, and what it then does with it.
  UNDONE = {
    method_removed: ["class Integer; def spare = 1; end", "Integer.remove_method(:spare) if Integer.method_defined?(:spare); n == 3"],
    method_undefined: ["class Integer; def spare = 1; end", "run('class Integer; undef spare; end') if Integer.method_defined?(:spare); n == 3"],
    singleton_method_removed: ["def Integer.spare = 1", "Integer.singleton_class.remove_method(:spare) if Integer.respond_to?(:spare); n == 3"],
    singleton_method_undefined: ["def Integer.spare = 1", "Integer.singleton_class.undef_method(:spare) if Integer.respond_to?(:spare); n == 3"],
    private: ["class Integer; def spare = 1; end", "Integer.send(:private, :spare); n == 3"],
    public: ["class Integer; def spare = 1; end", "Integer.send(:public, :spare); n == 3"],
    protected: ["class Integer; def spare = 1; end", "Integer.send(:protected, :spare); n == 3"]
  }.freeze

  def test_a_method_that_answers_no_without_asking_is_seen_however_it_is_called
    SILENT.each do |what, (made, code, answers)|
      assert_plain answers || [true, false], made, code, what
      assert_match(/\A(it calls Ruby's own (eql\?|equal\?|===?) |Ruby's own (===|eql\?) was kept as a Method)[^\n]*\z/, followed(made, code), what)
    end
  end

  # What changes `Integer === n`, and nothing of Integer's own.
  def test_a_module_mixed_into_the_singleton_class_stops_the_walk
    %i[include prepend].each do |way|
      code = "String.singleton_class.#{way}($mixed ||= Module.new { def ===(other) = other != 'ab' && super }); String === text"

      assert_plain [false, true], "", code, way
      assert_equal changing(way), followed("", code), way
    end
  end

  def test_a_change_to_integer_or_string_stops_the_walk_as_it_is_made
    CHANGES.each do |way, code|
      assert_includes [[-1, 5], [false, true]], plainly("", code), way
      assert_equal changing(way), followed("", code), way
    end
    UNDONE.each { |way, (made, code)| assert_equal changing(way), followed(made, code), way }
  end

  # A refinement may be made under another name, or by code that rescues whatever stops it.
  def test_a_refinement_stops_the_walk_however_it_is_made
    odd = "(Integer) { def abs = self == 4099 ? -1 : 5 }"
    {
      "class Module; alias improve refine; end" => "run('m = Module.new { improve#{odd} }; using m; proc { |n| n.abs }').call(n)",
      "SENT = 1" => "run('m = Module.new { send(:refine, Integer) { def abs = self == 4099 ? -1 : 5 } }; using m; proc { |n| n.abs }').call(n)",
      "RESCUED = 1" => "run('m = Module.new { begin; refine#{odd}; rescue Exception; nil; end }; using m; proc { |n| n.abs }').call(n)"
    }.each do |made, code|
      assert_plain [-1, 5], made, code, made
      assert_equal changing(:refine), followed(made, code), made
    end
  end

  # Ruby shows no call to C when the app has its own `method_added`, and this change leaves nothing behind.
  def test_an_own_method_added_hides_no_change
    code = "run('class Integer; def abs = self == 4099 ? -1 : 5; end'); n.abs.tap { run('class Integer; alias abs kept; end') }"
    ["class Module; def method_added(*) = nil; end", "class Integer; def self.method_added(*) = nil; end",
     "class Integer; define_singleton_method(:method_added) { |*| nil }; end", "class BasicObject; def self.method_added(*) = nil; end",
     "class Integer; def self.note(*) = nil; class << self; alias method_added note; end; end",
     "class Integer; def self.note(*) = nil; define_singleton_method(:method_added, method(:note)); end",
     "module Log; def note(*) = nil; alias method_added note; end; Module.prepend(Log)"].each do |own|
      made = "class Integer; alias kept abs; end\n#{own}"

      assert_plain [-1, 5], made, code, own
      assert_equal changing(:method_added), followed(made, code), own
      assert_equal "followed", followed(made, "n.abs > 5"), own
    end
  end

  # Ruby says nothing of a change when it calls one of these for it, so nothing is followed while the app has one.
  def test_a_hook_that_is_not_written_in_ruby_leaves_nothing_followed
    change = "run('class Integer; def abs = self == 4099 ? -1 : 5; end'); n.abs.tap { run('class Integer; alias abs kept; end') }"
    ["define_singleton_method(:method_added, &:itself)", "class << self; attr_writer :last; alias method_added last=; end",
     "def self.method_missing(*) = nil; class << self; undef_method :method_added; end"].each do |own|
      made = "class Integer; alias kept abs; #{own}; end"

      assert_plain [-1, 5], made, change, own
      assert_match(/\AInteger, String or an id has a method_added, or one like it, that hides a change/, followed(made, change), own)
    end
    assert_equal "followed", followed("class Mine; define_singleton_method(:method_added, &:itself); end", "n.abs > 5")
  end

  # What a value has its methods from can change too: a module that was mixed in, and a refinement that is in use.
  def test_a_change_to_a_mixed_in_module_or_a_refinement_stops_the_walk
    mixed = "module Mixed; def self.method_added(*) = nil; def self.method_removed(*) = nil; end; class Integer; prepend Mixed; end"
    kept = "module M; R = refine(Integer) { }; end"
    own = "class Refinement; def method_added(*) = nil; def method_removed(*) = nil; end"
    using = "run('using M; proc { |n| n.abs }').call(n)"
    odd = "(:abs) { self == 4099 ? -1 : 5 }"
    {
      mixed => "Mixed.define_method#{odd}; n.abs.tap { Mixed.send(:remove_method, :abs) }",
      kept => "M::R.send(:define_method, *[:abs]) { self == 4099 ? -1 : 5 }; #{using}.tap { M::R.send(:remove_method, :abs) }",
      "#{own}; #{kept}" => "M::R.send(:define_method, *[:abs]) { self == 4099 ? -1 : 5 }; #{using}.tap { M::R.send(:remove_method, :abs) }"
    }.each do |made, code|
      assert_plain [-1, 5], made, code, made
      assert_equal changing(:method_added), followed(made, code), made
    end
    # `Integer === n` comes from Class and Module, which can have hooks of their own too.
    made = "class Class; def self.method_added(*) = nil; def self.method_removed(*) = nil; end"
    code = "Class.define_method(:===) { |other| other != 4099 && super(other) }; (Integer === n).tap { Class.send(:remove_method, :===) }"
    assert_plain [false, true], made, code, made
    assert_equal changing(:method_added), followed(made, code)

    assert_equal "followed", followed(mixed, "n.abs > 5")
    assert_equal "followed", followed("module M; R = refine(Array) { }; end", "M::R.send(:define_method, :zork) { 1 }; n.abs > 5")
  end

  # Only Ruby's own `refine` makes a refinement, whatever its name.
  def test_a_method_that_is_only_named_refine_is_still_followed
    {
      "class Own; attr_reader :refine; def initialize = @refine = 1; end" => "Own.new.refine == n",
      "class Own; class << self; attr_reader :refine; end; end" => "Own.refine == n",
      "class Own; class << self; attr_reader :refine; private :refine; def own = refine; end; end" => "Own.own == n",
      "Own = Struct.new(:refine)" => "Own.new(1).refine == n",
      "Own = Data.define(:refine)" => "Own.new(refine: 1).refine == n"
    }.each { |made, code| assert_equal "followed", followed(made, code), made }
    made = "class Mod < Module; define_method(:improve, Module.instance_method(:refine)); end"

    assert_equal changing(:refine), followed(made, "Mod.new { improve(Integer) { } }; n == 3")
    # A Method keeps one that was taken out since.
    made = "class Module; alias improve refine; end\nM = Module.new\nIMPROVE = M.method(:improve)\nclass Module; remove_method :improve; end"
    assert_equal changing(:refine), followed(made, "IMPROVE.call(Integer) { }; n == 3")
  end

  # An object that nothing refers to any more is found again, or not, as Ruby collects.
  def test_looking_for_an_object_that_may_be_gone_stops_the_walk
    ["ObjectSpace.each_object(Class) { |one| one }; n == 3", "WEAK.getkey('a'); n == 3"].each do |code|
      assert_equal "it looks for an object that Ruby may have taken away", followed("WEAK = ObjectSpace::WeakKeyMap.new", code)
    end
  end

  # The twins: each does the same honestly, or to something that no unknown value is.
  def test_ordinary_code_is_still_followed
    {
      "class Code < String; alias same? ==; end" => 'Code.new("ab").same?(text)',
      "class Code < String; define_method(:same?, String.instance_method(:==)); end" => 'Code.new("ab").same?(text)',
      "class Code < String; def ==(other) = super; end" => 'Code.new("ab") == text',
      "class Integer; alias same? ==; end" => "4099.same?(n)",
      "class Code < String; end" => '"ab".eql?("ab") && 3.equal?(3) && Code.new("ab").eql?("ab") && text == "ab"',
      "module Marked; end\nclass String; include Marked; end" => "Marked === text",
      "class Mine; class << self; alias is? ===; end; end" => "Mine.is?(text)",
      "class << Comparable; alias is? ===; end" => "Comparable.is?(n) && n == 3",
      "class List < Array; alias same? eql?; end" => "List[3].same?([n])",
      "module Loud; def loud = upcase; end" => '(+"ab").extend(Loud).loud == "AB" && n == 3',
      "Pair = Struct.new(:a)" => "Class.new { include Comparable; def a = 1; private :a }.new; Struct.new(:a).new(n).a == 3 && Data.define(:a).new(a: n).a == 3",
      "OWN = Object.new" => "OWN.define_singleton_method(:a) { 1 }; Class.new(String) { def a = 1; remove_method :a }; n == 3"
    }.each { |made, code| assert_equal "followed", followed(made, code), "#{made} #{code}" }
  end

  # CRuby makes the hash of a method of C from the function alone, so a copy has it under any name and on any owner.
  def test_a_copy_of_the_identity_is_told_from_an_honest_alias
    made = <<~RUBY
      class Code < String; define_method(:copy, BasicObject.instance_method(:==)); alias again copy; alias same ==; def own(other) = self == other; end
      class Integer; define_method(:copy, BasicObject.instance_method(:equal?)); alias same ==; end
      ONE = +"ab"; ONE.define_singleton_method(:copy, ONE.method(:equal?))
    RUBY
    asked = "[[Code, :copy], [Code, :again], [Integer, :copy], [ONE.singleton_class, :copy], [Code, :same], [Code, :own], [Integer, :same], [String, :==], [Kernel, :===]]" \
            ".map { |owner, name| Pinky::Internal::Prover::RubysOwn.copy?(owner, name, Pinky::Internal::Prover::RubysOwn::IDENTITY) }"

    assert_equal ([true] * 4) + ([false] * 5), eval(ruby("#{made}require 'pinky/internal/proof'\np #{asked}"))
  end

  # A copy in place of the method that Integer or String has is refused before any walk, as any other change to one is.
  def test_the_identity_in_place_of_rubys_own_equality_is_refused
    { "Integer" => "4099 == n", "String" => '"ab" == text' }.each do |type, code|
      made = "class #{type}; define_method(:==, BasicObject.instance_method(:==)); end"

      assert_match(/\A#{type}#== isn't Ruby's own here/, followed(made, code))
    end
  end

  # The whole check, for the rows of the issue: a rule that a real call breaks never reads proved, and its twin does.
  def test_a_rule_that_a_real_call_breaks_is_never_proved
    code = 'class Code < String; alias same? eql?; end'
    refined = "run('m = Module.new { refine(Integer) { def abs = self == 4099 ? -1 : 5 } }; using m; proc { |n| n.abs }').call(input.n)"
    [
      [code, 'Code.new("ab").same?(input.text) ? -1 : 1', "text: 'ab', n: 0"],
      [SILENT["an alias on one object"][0], "AB.same?(input.text) ? -1 : 1", "text: 'ab', n: 0"],
      [SILENT["a copy on one object"][0], "AB.same?(input.text) ? -1 : 1", "text: 'ab', n: 0"],
      [SILENT["a copy of a Method that lived long, and was dropped"][0], "AB.same?(input.text) ? -1 : 1", "text: 'ab', n: 0"],
      ["", refined, "text: '', n: 4099"]
    ].each do |made, score, call|
      assert_equal "broken", ruby("#{shop(made, score)}begin; Shop.open(#{call}); puts 'kept'; rescue Pinky::Violation; puts 'broken'; end"), score
      refute_equal "proved", level(made, score), score
    end
    assert_equal "proved", level(code, 'Code.new("ab") == input.text ? 2 : 1')
    assert_equal "proved", level("", "input.n.abs")
  end

  private

  def changing(way) = "it changes what Integer, String or an id does while it runs (#{way})"

  def follow(made, code) = "require 'pinky'\n#{COMPILED}#{made}\ndef follow(n, text) = (#{code})\n"
  def followed(made, code) = ruby(follow(made, code) + FOLLOWS)
  def plainly(made, code) = eval(ruby("#{follow(made, code)}p [[4099, 'ab'], [3, 'x']].map { |n, text| follow(n, +text) }.uniq"))
  def assert_plain(answers, made, code, what) = assert_equal(answers, plainly(made, code), what)

  def level(made, score)
    ruby("#{shop(made, score)}require 'pinky/internal/proof'\nputs Pinky::Internal::Proof.run(Shop).levels.rules.first.level")
  end

  def shop(made, score)
    <<~RUBY
      require "pinky"
      #{COMPILED}#{made}
      module Shop
        extend Pinky::BoundedContext
        exposes :open
        class Opened < Pinky::Event; field :score, Integer; end
        class Box < Pinky::Aggregate
          field :score, Integer
          invariant("not negative") { |box| box.score >= 0 }
          evolve { creates(Opened) { |event| new(score: event.score) } }
        end
        class Open < Pinky::Operation
          creates Box
          emits Opened
          input { field :text, String; field :n, Integer }
          def decide(input) = [Opened.new(score: (#{score}))]
        end
      end
    RUBY
  end

  def ruby(code)
    out, status = Open3.capture2e(RbConfig.ruby, "-W0", "-I", LIB, "-e", code)
    assert status.success?, out
    out.chomp
  end
end
