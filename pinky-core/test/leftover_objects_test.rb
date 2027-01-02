# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"

# Some objects make the prover follow no code, wherever they are: Ruby's own comparison kept as a Method, a refinement of
# Integer or String, and a Hash with compare_by_identity turned into a proc. One that the app is done with changes no
# level, whether Ruby has taken it away yet or not (#223), and one that it keeps still stops the proof.
#
# Each case runs in a process of its own. Ruby collects only when it is told to there, so what is left behind is still there
# at the first look. It is made far down the stack, since Ruby keeps what an old frame seems to refer to.
class LeftoverObjectsTest < Minitest::Test
  MADE = {
    method: "3.method(:===)",
    refinement: "Module.new { refine(Integer) { def abs = 7 } }",
    refinement_of_string: "Module.new { refine(String) { def length = 7 } }",
    proc: "{ 3 => 1 }.compare_by_identity.to_proc"
  }.freeze
  APP = <<~RUBY
    require "pinky/internal/proof"

    module Shop
      extend Pinky::BoundedContext
      exposes :open, :add
      class Opened < Pinky::Event; end
      class Added < Pinky::Event
        field :n, Integer
      end
      class Box < Pinky::Aggregate
        field :n, Integer
        invariant("never negative") { |box| box.n >= 0 }
        evolve do
          creates(Opened) { new(n: 0) }
          on(Added) { |box, event| box.with(n: box.n + event.n) }
        end
      end
      class Open < Pinky::Operation
        creates Box
        emits Opened
        def decide(_input) = [Opened.new]
      end
      class Add < Pinky::Operation
        changes Box
        emits Added
        input { field :n, Integer, min: 0 }
        requires("a known size", refusal: :size) { |_box, _input| %<guard>s }
        def decide(_box, input) = [Added.new(n: input.n)]
      end
    end

    GC.start
    GC.disable
    module Counted
      def start(...) = ($collected += 1; super)
    end
    $collected = 0
    GC.singleton_class.prepend(Counted)
    KEPT = []
    def deep(frames, &made) = frames.zero? ? made.call : deep(frames - 1, &made)
    deep(100) { %<made>s; nil }
  RUBY
  LOOK = 'why = Pinky::Internal::Prover::Exploration.refusal; puts [$collected, why ? why.reason : "nothing"].join(" ")'
  CHECK = "levels = Pinky::Internal::Proof.run(Shop, bounds: Pinky::Internal::Search::BOUNDS.with(steps: 2)).levels; " \
          'puts [levels.rules.first.level, levels.unsteady ? "no answer" : "an answer"].join(" ")'

  def ran(made, code, guard: "true")
    out, status = Open3.capture2e(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), "-e", format(APP, made:, guard:) + code)
    assert status.success?, out
    out.chomp
  end

  def test_what_the_app_is_done_with_stops_no_proof
    left = MADE.transform_values { |made| "20.times { #{made} }" }
    { **left, all: left.values.join("; ") }.each { |what, made| assert_equal "1 nothing", ran(made, LOOK), what }
    assert_equal "proved an answer", ran(left.values.join("; "), CHECK)
  end

  # Ruby looks less often at what has been there for long, so a quick collection would leave it.
  def test_what_the_app_kept_for_long_and_then_let_go_stops_no_proof
    MADE.each do |what, made|
      long = "KEPT.concat(Array.new(20) { #{made} }); 5.times { GC.start }; $collected = 0; "

      assert_equal "1 nothing", ran("#{long}KEPT.clear", LOOK), what
      assert_match(/\A1 (?!nothing)/, ran(long, LOOK), what)
    end
  end

  # Its twin. However many there are, one look has Ruby collect once.
  def test_what_the_app_keeps_stops_the_proof
    kept = MADE.transform_values { |made| "KEPT << #{made}" }
    reasons = { method: "1 Ruby's own === was kept as a Method", refinement: "1 Integer#abs isn't Ruby's own here",
                refinement_of_string: "1 String#length isn't Ruby's own here",
                proc: "1 a Hash with compare_by_identity was turned into a proc" }
    reasons.each { |what, reason| assert_operator ran(kept[what], LOOK), :start_with?, reason }
    assert_operator ran(kept.values.join("; "), LOOK), :start_with?, "1 "
    kept.each { |what, made| assert_equal "searched an answer", ran(made, CHECK), what }
  end

  # Ruby can't take away a method that the app redefined, so collecting would only cost time, at every look. With something
  # left behind as well, it is still the answer.
  def test_a_method_that_the_app_redefined_is_the_answer_at_once
    { "class Integer; def abs = 7; end" => "0 Integer#abs isn't", "class String; alias long length; def length = long; end" => "0 String#length isn't",
      "class Integer; alias same? eql?; end" => "0 Integer#same? isn't", "class Integer; def self.===(other) = super; end" => "0 Integer.=== isn't",
      "class Integer; define_singleton_method(:method_added, &:itself); end" => "0 Integer, String or an id has a method_added",
      "20.times { #{MADE[:refinement]} }; class Integer; define_singleton_method(:method_added, &:itself); end" => "0 Integer, String or an id has",
      "20.times { #{MADE[:method]} }; class Integer; def abs = 7; end" => "0 Integer#abs isn't",
      "20.times { #{MADE[:refinement]} }; class String; def strip = self; end" => "1 String#strip isn't" }.each do |change, reason|
      assert_operator ran("eval(#{change.inspect}, TOPLEVEL_BINDING)", LOOK), :start_with?, reason
    end
    assert_operator ran("KEPT << #{MADE[:method]}", LOOK), :start_with?, "1 "
  end

  # Collecting runs the app's finalizers, and one of them can leave a hook that hides a change. The same look says so.
  def test_what_a_finalizer_leaves_behind_during_the_look_is_seen
    hook = "Integer.define_singleton_method(:singleton_method_added, &:itself)"
    { hook => /\A1 Integer, String or an id has a method_added/, "nil" => /\A1 nothing\z/ }.each do |left, answer|
      made = "ran = false; fin = proc { ran ||= (#{left}; true) }; 30.times { ObjectSpace.define_finalizer(Object.new, fin) }; 20.times { #{MADE[:method]} }"

      assert_match answer, ran(made, LOOK), left
    end
  end

  # One that is kept isn't hidden by others that are left behind.
  def test_one_that_is_kept_among_those_left_behind_stops_the_proof
    MADE.each_value do |kept|
      made = [*MADE.values.map { |left| "20.times { #{left} }" }, "KEPT << #{kept}"].join("; ")
      assert_equal "searched an answer", ran(made, CHECK), kept
    end
  end

  # Code that uses a refinement keeps it, though nothing names it any more.
  def test_a_refinement_that_only_the_code_using_it_refers_to_stops_the_proof
    made = 'KEPT << eval("module Gone; refine(Integer) { def abs = 7 }; end; using Gone; proc { |n| n.abs }", TOPLEVEL_BINDING.dup); ' \
           "Object.send(:remove_const, :Gone)"

    assert_match(/\A7 1 Integer#abs isn't Ruby's own here/, ran(made, "print KEPT.first.call(-3), ' '; #{LOOK}"))
  end

  # A guard that makes a Method each time it runs, on known values only.
  def test_a_guard_that_leaves_a_comparison_behind_is_followed
    assert_equal "proved an answer", ran("", CHECK, guard: "[1, 2].any?(&2.method(:===))")
  end

  def test_where_nothing_is_found_ruby_isnt_told_to_collect
    assert_equal "0 nothing", ran("", LOOK)
    assert_equal "proved an answer 0", ran("", "#{CHECK.sub(".join", ".push($collected).join")}")
  end
end
