# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

# What no rule's walk covers is walked too, so that a file which that code reads is heard: the check then gives no answer
# (#244, #229). Each case runs in a process of its own, since a file is read once.
class ReadByAnyWalkTest < Minitest::Test
  # `Open` rests on a table, which `late.rb` changes. Each case says who requires it, and when.
  APP = <<~RUBY
    require "pinky/internal/proof"

    module Table
      ROWS = { a: 0 }
    end
    JOBS = Queue.new

    module Shop
      extend Pinky::Module
      exposes :open

      class Opened < Pinky::Event
        field :score, Integer
      end

      class Box < Pinky::Aggregate
        field :score, Integer
        invariant("nonnegative score") { |box| box.score >= 0 }
        evolve { creates(Opened) { |event| new(score: event.score) } }
      end

      class Open < Pinky::Operation
        creates Box
        emits Opened
        def decide(_input) = [Opened.new(score: Table::ROWS[:a])]
      end

      class Filed < Pinky::Event
        field :n, Integer
      end

      class Folder < Pinky::Aggregate
        field :n, Integer
        evolve { creates(Filed) { |event| new(n: event.n) } }
      end

      class Add < Pinky::Operation
        creates Folder
        emits Filed
        def decide(_input) = [Filed.new(n: 0)]
      end

      %<more>s
    end

    %<before>s
    result = Pinky::Internal::Proof.run(Shop)
    puts result.levels.rules.first.level, result.levels.unsteady&.reason.to_s
  RUBY

  # An operation on an aggregate with no rules, whose `decide` requires the file for one input.
  UNWALKED = <<~RUBY
    class File_ < Pinky::Operation
      creates Folder
      emits Filed
      input { field :k, Integer }
      %<guard>s
      def decide(input)
        if input.k == 77
          %<first>s
          require LATE
        end
        [Filed.new(n: 0)]
      end
    end
  RUBY

  def test_an_operation_on_an_aggregate_with_no_rules
    assert_no_answer(check(format(UNWALKED, guard: "", first: "")))
  end

  # The look for a guard that keeps a rule walked such a `decide` for 5 seconds at most, so that a slow one was never
  # followed to its `require`: the answer changed with the load.
  def test_the_answer_is_the_same_whether_the_time_for_a_guard_runs_out_or_not
    guard = "requires(\"the number is not 5\", refusal: :no) { |input| input.k != 5 }"
    [0, 3600].each do |seconds|
      before = "kind = Pinky::Internal::Proof.const_get(:Vacuity)\nkind.send(:remove_const, :GUARD_SECONDS)\nkind.const_set(:GUARD_SECONDS, #{seconds})"

      assert_no_answer(check(format(UNWALKED, guard:, first: ""), before:))
    end
  end

  def test_the_guard_of_a_read
    assert_no_answer(check(<<~RUBY))
      class Peek < Pinky::Operation
        reads Folder
        answers :n
        input { field :k, Integer }
        requires("fine", refusal: :no) do |_folder, input|
          require LATE if input.k == 77
          true
        end
      end
    RUBY
  end

  def test_the_where_of_a_listing
    assert_no_answer(check(<<~RUBY))
      class Some < Pinky::Listing
        reads Folder
        answers :n
        where do |folder|
          require LATE if folder.n == 77
          true
        end
      end
    RUBY
  end

  def test_an_ensures_of_a_flow
    assert_no_answer(check(<<~RUBY))
      class Both < Pinky::Flow
        part Add
        ensures("fine") do |_before, after, _input|
          require LATE if after.folder.n == 77
          true
        end
      end
    RUBY
  end

  # One aggregate was in its second status before, and the other is in its first after: no walk of pairs has both.
  TWO_MACHINES = <<~RUBY
    class Moved < Pinky::Event; end

    class Door < Pinky::Aggregate
      machine(:status, refusal: :no) do
        on Filed, to: :shut
        on Moved, from: :shut, to: :open
      end
      evolve do
        creates(Filed) { |_| new }
        on(Moved) { |door, _| door }
      end
    end

    class Gate < Pinky::Aggregate
      machine(:status, refusal: :no) do
        on Filed, to: :down
        on Moved, from: :down, to: :up
      end
      evolve do
        creates(Filed) { |_| new }
        on(Moved) { |gate, _| gate }
      end
    end

    class Swing < Pinky::Operation
      changes Door
      emits Moved
      def decide(_door, _input) = [Moved.new]
    end

    class Lift < Pinky::Operation
      changes Gate
      emits Moved
      def decide(_gate, _input) = [Moved.new]
    end

    class Both < Pinky::Flow
      part Swing
      part Lift
      ensures("fine") do |before, after, _input|
        require LATE if before.door.status == :open && after.gate.status == :down
        true
      end
    end
  RUBY

  def test_every_combination_of_the_statuses_of_a_flow_is_walked
    assert_no_answer(check(TWO_MACHINES))
  end

  # A count bounds them, never a clock, and what is past it isn't walked (#272).
  def test_the_combinations_past_the_bound_arent_walked
    before = "walks = Pinky::Internal::Proof.const_get(:FileWalks)\nwalks.send(:remove_const, :MAX_COMBINATIONS)\nwalks.const_set(:MAX_COMBINATIONS, 2)"

    assert_equal ["proved", ""], check(TWO_MACHINES, before:)
  end

  # Not covered (#272): what comes after the place where such a walk stops is never followed, and the check passes, though
  # plain Ruby breaks the rule. This says what is true today.
  def test_a_file_required_after_a_stop_is_not_seen
    ensures = <<~RUBY
      class Both < Pinky::Flow
        part Add
        ensures("fine") do |_before, after, _input|
          if after.folder.n == 77
            JOBS << 1
            require LATE
          end
          true
        end
      end
    RUBY

    [format(UNWALKED, guard: "", first: "JOBS << 1"), ensures].each do |more|
      assert_equal ["proved", ""], check(more)
    end
  end

  # What stops such a walk takes nothing away, unlike a stop in a rule's walk (#236).
  def test_a_stop_takes_no_proved_away
    assert_equal ["proved", ""], check(<<~RUBY)
      class Some < Pinky::Listing
        reads Folder
        answers :n
        where do |folder|
          JOBS << 1 if folder.n == 77
          true
        end
      end
    RUBY
  end

  private

  def assert_no_answer(said)
    level, reason = said

    assert_equal "runtime", level
    assert_match(/\Ait read .*late\.rb while it ran/, reason.to_s)
  end

  def check(more, before: "")
    Dir.mktmpdir do |folder|
      late = File.join(folder, "late.rb")
      File.write(late, "Table::ROWS[:a] = -1\n")
      File.write(File.join(folder, "app.rb"), format(APP, more: more.gsub("LATE", late.inspect), before:))
      out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), File.join(folder, "app.rb"))
      assert_predicate status, :success?, err
      out.lines(chomp: true)
    end
  end
end
