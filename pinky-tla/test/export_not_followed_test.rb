# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# What the export can't follow is in the spec as a NotFollowed, and at its top. It is never left out (RFC 0016, "Exporting a
# slice", #178). Each case has a twin that is followed.
class ExportNotFollowedTest < Minitest::Test
  include Exported

  # A box with a label. `include?` is a question that the prover can't follow.
  BOXES = <<~'RUBY'
    module Boxes
      extend Pinky::BoundedContext
      class Packed < Pinky::Event
        field :label, String
        field :weight, Integer
      end
      class Weighed < Pinky::Event
        field :weight, Integer
      end
      class Box < Pinky::Aggregate
        field :label, String
        field :weight, Integer, min: 0, max: 50
        invariant("a box is labelled") { |box| box.label != "" }
        invariant("a box can be lifted", refusal: :heavy) { |box| box.weight <= 40 }
        evolve do
          creates(Packed) { |event| new(label: event.label, weight: event.weight) }
          on(Weighed) { |box, event| box.with(weight: event.weight) }
        end
      end
      class Pack < Pinky::Operation
        creates Box
        emits Packed
        input do
          field :label, String
          field :weight, Integer, min: 0, max: 50
        end
        requires("it is labelled", refusal: :no_label) { |input| input.label != "" }
        requires("it can be lifted", refusal: :heavy) { |input| input.weight <= 40 }
        def decide(input) = [Packed.new(label: input.label, weight: input.weight)]
      end
      class Weigh < Pinky::Operation
        changes Box
        emits Weighed
        input { field :weight, Integer, min: 0, max: 50 }
        requires("it can be lifted", refusal: :heavy) { |_, input| input.weight <= 40 }
        ensures("it weighs what was asked") { |_, after, input| after.weight == input.weight }
        def decide(_, input) = [Weighed.new(weight: input.weight)]
      end
      exposes :pack, :weigh
    end
  RUBY

  def boxes(...) = export("Boxes::Box", BOXES, ...)

  def assert_gap(words, export)
    assert_equal 1, export.gaps.size, export.gaps.map(&:to_s).inspect
    assert_match words, export.gaps.first.to_s
    assert_includes export.tla, "\\* NOT FOLLOWED."
    assert_includes export.tla, "\\*   #{export.gaps.first}"
  end

  def test_an_app_that_is_followed_has_no_gap
    right = boxes

    assert_empty right.gaps
    refute_match(/NotFollowed|NOT FOLLOWED/, right.tla)
    refute_match(/EXTENDS.*Pinky/, right.tla)
    assert_nil broken(real_java, right)
  end

  def test_a_guard_refuses_nothing_and_says_so
    wrong = boxes({ '{ |input| input.label != "" }' => '{ |input| input.label.include?("x") }' })

    assert_gap(%r{the guard "it is labelled" of Boxes::Pack, at app/boxes\.rb:\d+: String#include\?}, wrong)
    assert_match(%r{no_label:: NotFollowed\("app/boxes\.rb:\d+", TRUE\)$}, definition(wrong, "Pack"))
    assert_match(/heavy:: weight <= 40$/, definition(wrong, "Pack"))
    # So the spec allows what the code refuses, and TLC shows it.
    assert_equal :invariant, broken(real_java, wrong)
  end

  # A guard that is only not followed for some values keeps what is known of the others.
  def test_a_guard_that_is_followed_for_some_values_keeps_those
    wrong = boxes({ '{ |input| input.label != "" }' => '{ |input| input.label != "" && (input.weight > 5 || input.label.include?("x")) }' })

    assert_equal 1, wrong.gaps.size
    assert_match(/no_label:: Len\(label\) # 0 .*weight > 5.*NotFollowed/m, definition(wrong, "Pack"))
    assert_nil broken(real_java, wrong)
  end

  def test_an_invariant_is_named_and_listed
    wrong = boxes({ '{ |box| box.label != "" }' => '{ |box| !box.label.include?("x") }' })

    assert_gap(/a rule of Boxes::Box: "a box is labelled"/, wrong)
    assert_match(%r{\ABox_1 == NotFollowed\("app/boxes\.rb:\d+", TRUE\)\z}, definition(wrong, "Box_1"))
    assert_includes wrong.cfg, "  Box_1\n"
    assert_nil broken(real_java, wrong)
  end

  def test_a_postcondition_is_a_not_followed_too
    wrong = boxes({ "after.weight == input.weight" => "after.label.include?(\"x\")" })

    assert_gap(/a postcondition of Boxes::Weigh: "it weighs what was asked"/, wrong)
    assert_match(/NotFollowed\("app/, definition(wrong, "Weigh_ensures"))
    assert_checked wrong
  end

  # Each status of each state is followed apart, and a box has three: two of them, before and after, have 81 combinations, and
  # four have 6561 (#253).
  def test_a_rule_about_too_many_statuses_says_how_many_are_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone }\n"
    followed, too_many = [%w[a b], %w[a b c d]].map do |names|
      parts = names.map { |name| "part Weigh, box_id: :#{name}_id" }.join("; ")
      flow = "class WeighAll < Pinky::Flow; #{parts}; ensures('the first is light') { |_, after, _| after.a.weight <= 40 }; end\n    exposes :pack, :weigh, :weigh_all"
      boxes({ "    evolve do" => "#{machine}    evolve do", "exposes :pack, :weigh" => flow })
    end

    assert_empty followed.gaps
    assert_match(/box_after\[a_id\]\.weight <= 40/, followed.tla)
    assert_gap(/it is about states that can be in 6561 combinations of statuses, and at most 1000 are followed\z/, too_many)
  end

  # A status is no unknown, and each combination of them is walked apart. A rule that keeps one between calls answered for
  # all the others, with no gap (#356). Each case has a twin that keeps something too, but whose answer doesn't depend on it.
  def test_a_rule_that_keeps_a_status_between_calls_is_not_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone }\n"
    flows = lambda do |rule|
      flow = "KEPT = []\n    class WeighTwo < Pinky::Flow; part Weigh, box_id: :a_id; part Weigh, box_id: :b_id; " \
             "ensures('it holds') { |_, after, _| #{rule} }; end\n    exposes :pack, :weigh, :weigh_two"
      boxes({ "    evolve do" => "#{machine}    evolve do", "exposes :pack, :weigh" => flow })
    end
    kept_box, its_twin = flows.call("(KEPT << after.a)[0].status == :old"), flows.call("KEPT << after.a; after.a.status == :old")
    first_call, its_twin_too = flows.call("(KEPT << 1).size == 1 ? after.a.status == :new : true"), flows.call("KEPT << 1; after.a.status == :new")

    assert_gap(/it keeps an unknown value after its path has ended\z/, kept_box)
    # Not even for the statuses of the first call: those answered for the later calls too.
    assert_match(/\A[^\n]*\n\s*\/\\ NotFollowed\("app\/boxes\.rb:\d+", TRUE\)\z/, definition(kept_box, "WeighTwo_ensures"))
    assert_gap(/it doesn't do the same thing each time it runs\z/, first_call)
    assert_match(/NotFollowed\("app/, definition(first_call, "WeighTwo_ensures"))
    assert_empty its_twin.gaps
    assert_match(/box_after\[a_id\]\.status = "old"$/, definition(its_twin, "WeighTwo_ensures"))
    assert_empty its_twin_too.gaps
    assert_match(/box_after\[a_id\]\.status = "new"$/, definition(its_twin_too, "WeighTwo_ensures"))
    assert_checked kept_box, first_call, its_twin, its_twin_too
  end

  # Pinky's machine reads the status on every path of an effect, so only the app's own reads count. A status that decide or
  # evolve copied for its next call answered for all the others, with no gap (#439). Each has a twin that reads the status
  # itself, and one that copies it anew on each call.
  def test_a_decide_or_evolve_that_keeps_a_copied_status_is_not_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone }\n"
    weigh = ->(code, status) { boxes({ "    evolve do" => "#{machine}    evolve do", "  class Box" => "  KEPT = []\n  class Box", **code.call(status) }) }
    evolving = ->(status) { { "box.with(weight: event.weight)" => "box.with(weight: #{status} == :new ? 1 : 2)" } }
    deciding = ->(status) { { "def decide(_, input) = [Weighed.new(weight: input.weight)]" => "def decide(box, input) = [Weighed.new(weight: #{status} == :new ? 1 : 2)]" } }

    [evolving, deciding].each do |code|
      kept, read, copied = ["(KEPT[0] ||= box.status)", "box.status", "(KEPT[0] = box.status)"].map { |status| weigh.call(code, status) }

      assert_gap(/what Boxes::Weigh does to label, weight, status, at app\/boxes\.rb:\d+: it doesn't do the same thing each time it runs\z/, kept)
      refute_match(/weight = 1/, definition(kept, "Weigh"))
      [read, copied].each do |twin|
        assert_empty twin.gaps
        assert_match(/!\[box_id\]\.weight = IF box\[box_id\]\.status = "new" THEN 1 ELSE 2,$/, definition(twin, "Weigh"))
      end
      assert_checked kept, read, copied
    end
  end

  # A path of an effect that reads no status is compared without the status after, which the machine moves by the events. So
  # the events are compared: here decide picks one by what it kept, and both leave the same fields (#439). A kept status
  # is caught without them, as the call that copies it reads it. Its twin keeps a number too, but always picks Weighed.
  def test_an_effect_that_keeps_which_event_it_decides_is_not_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone; " \
              "on Lifted, from: :new, to: :gone; on Lifted, from: :old, to: :new }\n"
    deciding = lambda do |choice|
      boxes({ "    evolve do" => "#{machine}    evolve do", "  class Box" => "  KEPT = []\n  class Lifted < Pinky::Event\n    field :weight, Integer\n  end\n  class Box",
              "on(Weighed) { |box, event| box.with(weight: event.weight) }" =>
                "on(Weighed) { |box, event| box.with(weight: event.weight) }\n          on(Lifted) { |box, event| box.with(weight: event.weight) }",
              "emits Weighed\n    input { field :weight" => "emits Weighed, Lifted\n    input { field :weight",
              "def decide(_, input) = [Weighed.new(weight: input.weight)]" =>
                "def decide(_, input) = [#{choice} ? Weighed.new(weight: input.weight) : Lifted.new(weight: input.weight)]" })
    end
    kept, its_twin = deciding.call("(KEPT << 1).size.odd?"), deciding.call("(KEPT << 1).size.positive?")

    assert_gap(/what Boxes::Weigh does to label, weight, status, at app\/boxes\.rb:\d+: it doesn't do the same thing each time it runs\z/, kept)
    assert_empty its_twin.gaps
    assert_match(/!\[box_id\]\.status = IF box\[box_id\]\.status = "new" THEN "old" ELSE "gone"\]$/, definition(its_twin, "Weigh"))
    assert_checked kept, its_twin
  end

  # Pinky's machine makes the state after each event anew. With two events, evolve reads the status of the one between
  # them, and that read counts too. Lifted keeps the status, so that state's status depends on the combination.
  def test_an_evolve_that_keeps_the_status_between_two_events_is_not_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone; " \
              "on Lifted, from: :new, to: :new; on Lifted, from: :old, to: :old }\n"
    evolving = lambda do |status|
      boxes({ "    evolve do" => "#{machine}    evolve do", "  class Box" => "  KEPT = []\n  class Lifted < Pinky::Event\n    field :weight, Integer\n  end\n  class Box",
              "on(Weighed) { |box, event| box.with(weight: event.weight) }" =>
                "on(Weighed) { |box, event| box.with(weight: #{status} == :new ? 1 : 2) }\n          on(Lifted) { |box, event| box.with(weight: event.weight) }",
              "emits Weighed\n    input { field :weight" => "emits Weighed, Lifted\n    input { field :weight",
              "def decide(_, input) = [Weighed.new(weight: input.weight)]" => "def decide(_, input) = [Lifted.new(weight: input.weight), Weighed.new(weight: input.weight)]" })
    end
    kept, read = evolving.call("(KEPT[0] ||= box.status)"), evolving.call("box.status")

    assert_gap(/what Boxes::Weigh does to label, weight, status, at app\/boxes\.rb:\d+: it doesn't do the same thing each time it runs\z/, kept)
    assert_empty read.gaps
    assert_match(/!\[box_id\]\.weight = IF box\[box_id\]\.status = "new" THEN 1 ELSE 2,$/, definition(read, "Weigh"))
    assert_checked kept, read
  end

  # A reader of the status that the app wrote runs when Pinky's machine reads the status, so an effect isn't followed. Nor is a
  # rule: each of its reads looks new, also when the reader answers with a status it kept (#450). So the rule here, which the
  # first status kept would make FALSE, is not followed, and neither is any other code about Box.
  def test_code_about_an_aggregate_with_its_own_reader_of_the_status_is_not_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone }\n"
    flow = "class WeighTwo < Pinky::Flow; part Weigh, box_id: :a_id; part Weigh, box_id: :b_id; " \
           "ensures('it holds') { |_, after, _| after.a.status == :old }; end\n    exposes :pack, :weigh, :weigh_two"
    own = boxes({ "    evolve do" => "#{machine}    prepend(Module.new { def status = (KEPT[0] ||= super) })\n    evolve do", "  class Box" => "  KEPT = []\n  class Box",
                  "exposes :pack, :weigh" => flow })

    # Weigh, its guard and its postcondition, WeighTwo's rule, and Box's two invariants.
    assert_equal 6, own.gaps.size, own.gaps.map(&:to_s).inspect
    own.gaps.each { |gap| assert_match(/: Boxes::Box has its own reader of status, which Pinky can't tell from its machine's\z/, gap.to_s) }
    assert_match(/NotFollowed\("app/, definition(own, "WeighTwo_ensures"))
    refute_match(/FALSE/, definition(own, "WeighTwo_ensures"))
  end

  # A rule reads the status itself, so one that it copies was noticed already. One that it reads around the reader, or from a
  # copy made with `with`, is too.
  def test_a_rule_that_keeps_a_status_read_around_its_reader_is_not_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone }\n"
    flows = lambda do |status|
      flow = "KEPT = []\n    class WeighTwo < Pinky::Flow; part Weigh, box_id: :a_id; part Weigh, box_id: :b_id; " \
             "ensures('it holds') { |_, after, _| #{status} == :old }; end\n    exposes :pack, :weigh, :weigh_two"
      boxes({ "    evolve do" => "#{machine}    evolve do", "exposes :pack, :weigh" => flow })
    end
    kept, read = flows.call("(KEPT[0] ||= after.a.instance_variable_get(:@status))"), flows.call("after.a.instance_variable_get(:@status)")
    kept_copy, read_copy = flows.call("(KEPT[0] ||= after.a.with(weight: 0).status)"), flows.call("after.a.with(weight: 0).status")

    [kept, kept_copy].each do |export|
      assert_gap(/it doesn't do the same thing each time it runs\z/, export)
      assert_match(/NotFollowed\("app/, definition(export, "WeighTwo_ensures"))
    end
    [read, read_copy].each do |export|
      assert_empty export.gaps
      assert_match(/box_after\[a_id\]\.status = "old"$/, definition(export, "WeighTwo_ensures"))
    end
    assert_checked kept, read, kept_copy, read_copy
  end

  # Ruby's ordinary ways to keep a state or a status apart from the state that a walk gives: a copy made with dup, clone or
  # Marshal, and a Hash or a Struct that holds it (#450). A copy made with dup has nothing of the state but its values, so
  # it is made to note its status too. Each has a twin that reads the same way, and keeps nothing.
  def test_a_rule_that_keeps_a_copied_or_held_state_is_not_followed
    ways = { "B.dup" => "B.dup.status", "B.clone" => "B.clone.status", "{ box: B }" => "{ box: B }[:box].status",
             "Struct.new(:box).new(B)" => "Struct.new(:box).new(B).box.status" }
    ways.each do |holder, twin|
      kept = kept_in_a_rule("(KEPT[0] ||= #{holder.gsub("B", "after.a")})#{twin.delete_prefix(holder)}")
      read = kept_in_a_rule(twin.gsub("B", "after.a"))

      assert_gap(/a postcondition of Boxes::WeighTwo: "it holds", at app\/boxes\.rb:\d+: it keeps an unknown value after its path has ended\z/, kept)
      assert_match(/NotFollowed\("app/, definition(kept, "WeighTwo_ensures"))
      assert_empty read.gaps
      assert_match(/box_after\[a_id\]\.status = "old"$/, definition(read, "WeighTwo_ensures"))
      assert_checked kept, read
    end
  end

  # Marshal can't copy a state that notes its status, so a rule that copies one with it isn't followed, whether it keeps the
  # copy or not. That is a limit, named as a gap.
  def test_a_rule_that_copies_a_state_with_marshal_is_not_followed
    [kept_in_a_rule("(KEPT[0] ||= Marshal.load(Marshal.dump(after.a))).status"), kept_in_a_rule("Marshal.load(Marshal.dump(after.a)).status")].each do |export|
      assert_gap(/a postcondition of Boxes::WeighTwo: "it holds", at app\/boxes\.rb:\d+: Ruby raises a TypeError/, export)
    end
  end

  # A decide or an evolve that keeps a copy made with dup (#450). Its twin reads the status of such a copy, and keeps nothing.
  def test_a_decide_or_evolve_that_keeps_a_copy_made_with_dup_is_not_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone }\n"
    weigh = ->(code, status) { boxes({ "    evolve do" => "#{machine}    evolve do", "  class Box" => "  KEPT = []\n  class Box", **code.call(status) }) }
    evolving = ->(status) { { "box.with(weight: event.weight)" => "box.with(weight: #{status} == :new ? 1 : 2)" } }
    deciding = ->(status) { { "def decide(_, input) = [Weighed.new(weight: input.weight)]" => "def decide(box, input) = [Weighed.new(weight: #{status} == :new ? 1 : 2)]" } }

    [evolving, deciding].each do |code|
      kept, read = ["(KEPT[0] ||= box.dup).status", "box.dup.status"].map { |status| weigh.call(code, status) }

      assert_gap(/what Boxes::Weigh does to label, weight, status, at app\/boxes\.rb:\d+: it keeps an unknown value after its path has ended\z/, kept)
      refute_match(/weight = 1/, definition(kept, "Weigh"))
      assert_empty read.gaps
      assert_match(/!\[box_id\]\.weight = IF box\[box_id\]\.status = "new" THEN 1 ELSE 2,$/, definition(read, "Weigh"))
      assert_checked kept, read
    end
  end

  # A status read inside a fiber of the app's own is noted as any other (#450). So is one of the state between two events,
  # which Pinky's machine makes. Each has a twin that reads it there, and keeps nothing.
  def test_a_status_kept_from_inside_a_fiber_is_not_followed
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone; " \
              "on Lifted, from: :new, to: :new; on Lifted, from: :old, to: :old }\n"
    evolving = lambda do |status|
      boxes({ "    evolve do" => "#{machine}    evolve do", "  class Box" => "  KEPT = []\n  class Lifted < Pinky::Event\n    field :weight, Integer\n  end\n  class Box",
              "on(Weighed) { |box, event| box.with(weight: event.weight) }" =>
                "on(Weighed) { |box, event| box.with(weight: #{status} == :new ? 1 : 2) }\n          on(Lifted) { |box, event| box.with(weight: event.weight) }",
              "emits Weighed\n    input { field :weight" => "emits Weighed, Lifted\n    input { field :weight",
              "def decide(_, input) = [Weighed.new(weight: input.weight)]" => "def decide(_, input) = [Lifted.new(weight: input.weight), Weighed.new(weight: input.weight)]" })
    end
    kept, read = evolving.call("Fiber.new { KEPT[0] ||= box.status }.resume"), evolving.call("Fiber.new { box.status }.resume")
    kept_rule, read_rule = kept_in_a_rule("Fiber.new { KEPT[0] ||= after.a.status }.resume"), kept_in_a_rule("Fiber.new { after.a.status }.resume")

    assert_gap(/what Boxes::Weigh does to label, weight, status, at app\/boxes\.rb:\d+: it doesn't do the same thing each time it runs\z/, kept)
    assert_empty read.gaps
    assert_match(/!\[box_id\]\.weight = IF box\[box_id\]\.status = "new" THEN 1 ELSE 2,$/, definition(read, "Weigh"))
    assert_gap(/it doesn't do the same thing each time it runs\z/, kept_rule)
    assert_empty read_rule.gaps
    assert_match(/box_after\[a_id\]\.status = "old"$/, definition(read_rule, "WeighTwo_ensures"))
    assert_checked kept, read, kept_rule, read_rule
  end

  # A block that instance_eval or instance_exec runs with a state as self can read @status past every reader, and keep it.
  # Pinky can't tell whether it keeps it, so it isn't followed either way (#450). The twin reads it with the reader there.
  def test_a_rule_that_runs_a_block_which_reads_the_status_variable_is_not_followed
    reads = %w[instance_eval instance_exec].flat_map { |method| ["after.a.#{method} { KEPT[0] ||= @status }", "after.a.#{method} { @status }"] }
    reads.each do |status|
      assert_gap(/a postcondition of Boxes::WeighTwo: "it holds", at app\/boxes\.rb:\d+: it runs code with a state as self, by instance_e(val|xec), that reads its status past its reader\z/,
                 kept_in_a_rule(status))
    end
    assert_gap(/by instance_eval, that reads its status past its reader\z/, kept_in_a_rule('after.a.instance_eval("@status")'))
    read = kept_in_a_rule("after.a.instance_exec { status }")

    assert_empty read.gaps
    assert_match(/box_after\[a_id\]\.status = "old"$/, definition(read, "WeighTwo_ensures"))
    assert_checked read
  end

  # A method of the aggregate that reads @status itself, or another name of the reader, can keep the status where no noted
  # reader sees it. So code that calls one isn't followed, whether the method keeps the status or not (#450). Only that
  # code: Weigh, its guard and its postcondition, and Box's two invariants don't call it (#460). The twin's method reads it
  # with the reader.
  def test_code_that_calls_a_method_which_reads_the_status_past_its_reader_is_not_followed
    kept, read, in_a_block, plain = ["(KEPT[0] ||= @status)", "@status", "[0].map { KEPT[0] ||= @status }.first", "status"].map do |body|
      kept_in_a_rule("after.a.seen", { "invariant(\"a box is labelled\")" => "def seen = #{body}\n    invariant(\"a box is labelled\")" })
    end
    private_one = kept_in_a_rule("after.a.__send__(:seen)", { "invariant(\"a box is labelled\")" => "private def seen = @status\n    invariant(\"a box is labelled\")" })
    named = kept_in_a_rule("(KEPT[0] ||= after.a.seen)", { "  class Pack < Pinky::Operation" => "  Box.alias_method(:seen, :status)\n  class Pack < Pinky::Operation" })

    { kept => "which reads @status itself", read => "which reads @status itself", in_a_block => "which reads @status itself",
      private_one => "which reads @status itself", named => "which is another name of status" }.each do |export, how|
      assert_gap(/\Aa postcondition of Boxes::WeighTwo: "it holds", at app\/boxes\.rb:\d+: it calls Boxes::Box#seen, #{how}, past the reader that Pinky follows\z/, export)
      assert_match(/NotFollowed\("app/, definition(export, "WeighTwo_ensures"))
    end
    assert_empty plain.gaps
    assert_match(/box_after\[a_id\]\.status = "old"$/, definition(plain, "WeighTwo_ensures"))
    assert_checked plain, kept
  end

  # Such a method that no code calls, as a helper for a view, leaves every rule and effect followed (#460). Its twin's rule
  # calls it, and only that rule isn't followed.
  def test_a_method_that_reads_the_status_past_its_reader_and_that_no_code_calls_leaves_the_export_whole
    helper = { "invariant(\"a box is labelled\")" => "def open? = @status == :new\n    invariant(\"a box is labelled\")" }
    unused, used = kept_in_a_rule("after.a.status", helper), kept_in_a_rule("(after.a.open? ? :old : after.a.status)", helper)
    plain = kept_in_a_rule("after.a.status")

    assert_empty unused.gaps
    assert_equal plain.tla, unused.tla
    assert_gap(/\Aa postcondition of Boxes::WeighTwo: "it holds", at app\/boxes\.rb:\d+: it calls Boxes::Box#open\?, which reads @status itself, past the reader that Pinky follows\z/, used)
    assert_checked unused, used
  end

  # A rule of a flow over two boxes, which compares `status` with :old.
  def kept_in_a_rule(status, changes = {})
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :new; on Weighed, from: :new, to: :old; on Weighed, from: :old, to: :gone }\n"
    flow = "class WeighTwo < Pinky::Flow; part Weigh, box_id: :a_id; part Weigh, box_id: :b_id; " \
           "ensures('it holds') { |_, after, _| #{status} == :old }; end\n    exposes :pack, :weigh, :weigh_two"
    boxes({ "    evolve do" => "#{machine}    evolve do", "  class Box" => "  KEPT = []\n  class Box", "exposes :pack, :weigh" => flow, **changes })
  end

  # Another module's status reaches a flow's rule through an exposed read, which Pinky calls. That read is the rule's, and
  # counts: only the machine's own reads don't (#439).
  def test_a_status_that_a_flow_sees_through_a_read_is_followed
    desks = <<~'RUBY'
      module Desks
        extend Pinky::BoundedContext
        class Opened < Pinky::Event; end
        class Closed < Pinky::Event; end
        class Desk < Pinky::Aggregate
          machine(:status, refusal: :gone) { on Opened, to: :open; on Closed, from: :open, to: :closed }
          evolve { creates(Opened) { |_| new }; on(Closed) }
        end
        class OpenDesk < Pinky::Operation
          creates Desk
          emits Opened
          def decide(_) = [Opened.new]
        end
        class CloseDesk < Pinky::Operation
          changes Desk
          emits Closed
          def decide(_, _) = [Closed.new]
        end
        class CheckDesk < Pinky::Operation
          reads Desk
          answers :status
        end
        class DeskStatus < Pinky::Operation
          reads Desk
          answers :status
        end
        exposes :open_desk, :close_desk, :desk_status
        exposes :check_desk, to: :flows
      end
    RUBY
    flow = "class WeighAtDesk < Pinky::Flow; part Desks::CheckDesk; part Weigh; " \
           "ensures('the desk is open') { |_, after, _| after.desk.status == :open }; end\n    exposes :pack, :weigh, :weigh_at_desk"
    seen = export("Boxes::Box", desks + BOXES, { "exposes :pack, :weigh" => flow })

    assert_empty seen.gaps
    assert_match(/desk_after\[desk_id\]\.status = "open"$/, definition(seen, "WeighAtDesk_ensures"))
  end

  # Any value within the field's limits that keeps the rules: 41 is within them, and breaks "a box can be lifted".
  def test_an_effect_is_any_value_that_keeps_the_rules
    wrong = boxes({ "[Weighed.new(weight: input.weight)]" => "[Weighed.new(weight: input.weight.to_s.size)]" })

    assert_gap(/what Boxes::Weigh does to label, weight, at app/, wrong)
    assert_match(%r{\AWeigh_any_weight == NotFollowed\("app/boxes\.rb:\d+", Box_weight \\cap 0\.\.50\)\z}, definition(wrong, "Weigh_any_weight"))
    assert_match(/Box_weight = \{.*\b41\b.*\}/, wrong.cfg)
    # Each call of Weigh tries every label and weight that it may leave, so the calls to try count them too (#498). The export counts 3
    # ids of boxes for each action, then each value asked for, and for Weigh each label and each weight left.
    size = ->(name) { tried(wrong, name).size }
    calls = (3 * size.call("Pack_label") * size.call("Pack_weight")) + (3 * size.call("Weigh_weight") * size.call("Box_label") * size.call("Box_weight"))
    assert_includes wrong.cfg, "\\* Each state has at most #{Pinky::Internal::Search::Result.grouped(calls)} calls to try.\n"
    assert_nil broken(real_java, wrong)
    # It can really be another one than what was asked.
    java = real_java
    other = 'Same == \A id \in DOMAIN box : \A weight \in Weigh_any_weight : box[id].weight = weight'
    assert_equal :invariant, broken(java, wrong, more: other, rules: %w[Same])
  end

  # A rule about another field that the code breaks still shows: the call isn't taken away.
  def test_what_stands_for_an_effect_hides_no_other_mistake
    strips = { "Packed.new(label: input.label," => "Packed.new(label: input.label.strip," }
    right = boxes(strips)
    assert_equal ["label"], right.gaps.flat_map(&:names).map(&:to_s)
    assert_nil broken(real_java, right)

    wrong = boxes({ **strips, "strip, weight: input.weight" => "strip, weight: input.weight + 5" })
    assert_match(/Pack_keeps/, definition(wrong, "Pack"))
    assert_equal :invariant, broken(real_java, wrong)
  end

  def test_an_effect_that_fails_is_one_that_is_not_followed
    wrong = boxes({ "[Weighed.new(weight: input.weight)]" => "[Weighed.new(weight: input.weight + 20)]" })

    assert_match(/what Boxes::Weigh does to label, weight, .*it fails there, with Pinky::Violation/, wrong.gaps.first.to_s)
    assert_match(/Weigh_any_weight/, definition(wrong, "Weigh"))
    assert_checked wrong
  end

  # strip.empty? leaves a no-break space, and Blank doesn't.
  def test_only_the_question_that_blank_means_is_written_as_blank
    blank = boxes({ 'invariant("a box is labelled") { |box| box.label != "" }' => 'invariant("a box is labelled") { |box| !box.label.strip.match?(/\A[[:space:]]*\z/) }' })
    assert_empty blank.gaps
    assert_match(/: ~Blank\(box\[box_id\]\.label\)\z/, definition(blank, "Box_1"))

    [".strip.empty?", ".match?(/\\A[[:space:]]*\\z/)"].each do |asked|
      other = boxes({ 'invariant("a box is labelled") { |box| box.label != "" }' => "invariant(\"a box is labelled\") { |box| !box.label#{asked} }" })
      assert_gap(/which isn't what Blank means/, other)
      refute_match(/Blank\(/, other.tla.gsub(/^\\\*.*/, ""))
      assert_checked other
    end
    assert_checked blank
  end

  # TLC counts two characters for it, and Ruby one. A comment can have it.
  def test_a_text_that_tla_can_not_write_is_not_followed
    ferry = boxes({ 'input.label != ""' => 'input.label != "🚢"' })
    assert_gap(/it compares a text with one that TLA\+ can't write/, ferry)
    refute_match(/🚢/, ferry.tla)

    accent = boxes({ 'input.label != ""' => 'input.label != "\"é\\\\"', '"it is labelled"' => '"it is labelled 🚢"' })
    assert_empty accent.gaps
    assert_includes definition(accent, "Pack"), 'label # "\"é\\\\"'
    assert_includes accent.tla, "it is labelled 🚢"
    assert_equal :invariant, broken(real_java, accent)
    assert_checked ferry
  end

  # Part of the export was then made without that file, and it can change what the code does (#229).
  def test_an_app_that_reads_a_file_while_it_is_followed_has_no_export
    write("rates.rb", "MOST_WEIGHT = 40\n")
    late = { "input.weight <= 40" => "require \"#{path("rates")}\"; input.weight <= 40" }

    assert_no_answer(/no export of Boxes::Box: it read .*rates\.rb while it ran.*\nNext: require .*rates\.rb where the app loads/m) { boxes(late) }
    # It is read by now, as an app that loads it first would have it.
    assert_empty boxes(late).gaps
  ensure
    Object.__send__(:remove_const, :MOST_WEIGHT) if Object.const_defined?(:MOST_WEIGHT)
  end

  def test_an_aggregate_with_its_own_way_of_making_one_is_not_followed
    own = boxes({ "    evolve do" => "    def initialize(**) = super\n    evolve do" })

    assert_includes own.gaps.map(&:to_s).join("\n"), "has its own initialize"
    assert_match(/Box_1 == NotFollowed/, own.tla)
    assert_nil broken(real_java, own)
    # In every status that it can have.
    machine = "    machine(:status, refusal: :gone) { on Packed, to: :here; on Weighed, from: :here, to: :gone }\n"
    own = boxes({ "    evolve do" => "#{machine}    def initialize(**) = super\n    evolve do" })
    assert_match(/Box_1 == NotFollowed/, own.tla)
    assert_checked own
  end

  # An answer that a later part of a flow stores.
  CRATES = "#{BOXES.sub("exposes :pack, :weigh", "exposes :pack, :weigh, :copy_weight").sub(/^end\n\z/, "")}#{<<~'RUBY'.gsub(/^/, "  ")}end\n"
    class Read < Pinky::Operation
      reads Box
      answers doubled: Integer
    end
    class Box
      def doubled = weight * 2
    end
    class Crated < Pinky::Event
      field :weight, Integer
    end
    class Crate < Pinky::Aggregate
      field :weight, Integer, min: 0
      evolve { creates(Crated) { |event| new(weight: event.weight) } }
    end
    class Fill < Pinky::Operation
      creates Crate
      emits Crated
      input { field :doubled, Integer, min: 0 }
      def decide(input) = [Crated.new(weight: input.doubled)]
    end
    class CopyWeight < Pinky::Flow
      part Read
      part Fill
    end
  RUBY

  def test_an_answer_is_any_value_and_never_an_input
    right = export("Boxes::Crate", CRATES)
    assert_empty right.gaps
    assert_equal "Read_doubled(before, box_id) == before[box_id].weight * 2", definition(right, "Read_doubled")

    wrong = export("Boxes::Crate", CRATES, { "weight * 2" => "weight.to_s.size" })
    assert_gap(/what Boxes::Read answers as doubled/, wrong)
    assert_match(/\ARead_any_answer_doubled == NotFollowed\("app/, definition(wrong, "Read_any_answer_doubled"))
    assert_match(/\\E any_answer_doubled \\in Read_any_answer_doubled :/, definition(wrong, "CopyWeight"))
    refute_match(/CopyWeight_doubled/, wrong.tla)
    assert_nil broken(real_java, wrong, steps: 4)
    assert_checked right
  end
end
