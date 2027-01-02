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
      extend Pinky::BoundedContext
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
    puts result.levels.rules.first.level, result.levels.unsteady&.reason.to_s, result.levels.rules.first.reason.to_s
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
  FLOW_OF_TWO = <<~RUBY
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
        %<ensures>s
      end
    end
  RUBY

  def test_every_combination_of_the_statuses_of_a_flow_is_walked
    assert_no_answer(check(format(FLOW_OF_TWO, ensures: "require LATE if before.door.status == :open && after.gate.status == :down\ntrue")))
  end

  # A listing calls each name that it answers, and the app may write that reader itself.
  def test_an_aggregates_own_reader_that_a_listing_answers
    assert_no_answer(check(<<~RUBY))
      class Folder < Pinky::Aggregate
        def n
          require LATE if @n == 77
          @n
        end
      end

      class Some < Pinky::Listing
        reads Folder
        answers :n
      end
    RUBY
  end

  def test_a_computed_answer_of_a_listing
    assert_no_answer(check(<<~RUBY))
      class Folder < Pinky::Aggregate
        def double
          require LATE if n == 77
          n * 2
        end
      end

      class Some < Pinky::Listing
        reads Folder
        answers double: Integer
      end
    RUBY
  end

  # Every call builds the listing's input, though no `where` is given it.
  def test_the_input_of_a_listing_with_its_own_initialize
    assert_no_answer(check(<<~RUBY))
      class Some < Pinky::Listing
        reads Folder
        answers :n
        input do
          def initialize(**values)
            require LATE
            super
          end
        end
      end
    RUBY
  end

  # A flow makes what its rules see before it looks for one, so another module's read runs where the flow has none.
  def test_another_modules_read_in_a_flow_with_no_ensures
    assert_no_answer(check(<<~RUBY))
      module Other
        extend Pinky::BoundedContext
        exposes :look
        exposes :swing, to: :flows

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

          def shown
            require LATE if status == :open
            1
          end
        end

        class Look < Pinky::Operation
          reads Door
          answers shown: Integer
          requires("the door is shut", refusal: :open) { |door, _input| door.status == :shut }
        end

        class Swing < Pinky::Operation
          changes Door
          emits Moved
          def decide(_door, _input) = [Moved.new]
        end
      end

      class Both < Pinky::Flow
        part Other::Swing
      end
    RUBY
  end

  # A read and a listing are walked from every status, not only the first.
  def test_the_second_status_of_a_read_and_of_a_listing
    door = <<~RUBY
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
    RUBY
    read = <<~RUBY
      class Peek < Pinky::Operation
        reads Door
        answers :status
        requires("fine", refusal: :no) do |door, _input|
          require LATE if door.status == :open
          true
        end
      end
    RUBY
    listing = <<~RUBY
      class Some < Pinky::Listing
        reads Door
        where do |door|
          require LATE if door.status == :open
          true
        end
      end
    RUBY

    [read, listing].each { |one| assert_no_answer(check(door + one)) }
  end

  # A flow that creates an aggregate under one name and reads it under another: before the flow it didn't exist under
  # either.
  TWO_NAMES = <<~RUBY
    class Put < Pinky::Event
      field :n, Integer
    end

    class Shelf < Pinky::Aggregate
      field :n, Integer
      %<machine>s
      evolve { creates(Put) { |event| new(n: event.n) } }
    end

    class Fill < Pinky::Operation
      creates Shelf
      emits Put
      input { field :n, Integer }
      def decide(input) = [Put.new(n: input.n)]
    end

    class Noted < Pinky::Event
      field :noted_id, Pinky::Id
    end

    class Note < Pinky::Aggregate
      field :noted_id, Pinky::Id
      evolve { creates(Noted) { |event| new(noted_id: event.noted_id) } }
    end

    class AddNote < Pinky::Operation
      creates Note
      emits Noted
      input { field :shelf_id, Pinky::Id }
      answers :noted_id
      def decide(input) = [Noted.new(noted_id: input.shelf_id)]
    end

    class See < Pinky::Operation
      reads Shelf
      answers :n
    end

    class Both < Pinky::Flow
      part Fill
      part AddNote
      part See, shelf_id: :noted_id, n: :seen
      ensures("fine") do |before, after, _input|
        %<ensures>s
      end
    end
  RUBY

  def test_an_aggregate_that_a_flow_creates_didnt_exist_before_under_its_other_name
    ["", "machine(:status, refusal: :no) { on Put, to: :kept }"].each do |machine|
      assert_no_answer(check(format(TWO_NAMES, machine:, ensures: "require LATE if before.noted.nil? && after.noted.n == 77\ntrue")))
    end
    assert_equal ["proved", ""], check(format(TWO_NAMES, machine: "", ensures: "before.noted.nil? && after.noted.n == 77\ntrue"))
  end

  # No part creates a Door or a Gate, so both existed before: nothing is walked for one that didn't.
  def test_an_aggregate_that_no_part_creates_existed_before
    ensures = "require LATE if before.door.nil? || before.gate.nil?\ntrue"

    assert_equal ["proved", ""], check(format(FLOW_OF_TWO, ensures:))
  end

  # Which status an aggregate has is asked when the rule first reads it. Only one of the sixteen ways two aggregates can
  # be, before and after, reaches the file here.
  def test_one_combination_of_two_aggregates_statuses
    assert_no_answer(check(format(FLOW_OF_TWO, ensures: <<~RUBY)))
      was = [before.door.status, before.gate.status]
      require LATE if was == [:open, :down] && after.door.status == :open && after.gate.status == :down
      true
    RUBY
  end

  def test_a_status_that_is_read_twice_is_the_same_both_times
    assert_no_answer(check(format(FLOW_OF_TWO, ensures: <<~RUBY)))
      first = before.door.status
      require LATE if first == :open && before.door.status == :open
      true
    RUBY
  end

  # Ruby runs each of these from where the walk can still ask a question.
  def test_a_status_that_is_first_read_inside_other_code
    ["begin; before.door.status; rescue StandardError; :none; end",
     "begin; 1; ensure; read = before.door.status; end && read",
     "[1, 2].sort_by { before.door.status == :open ? 1 : 0 } && before.door.status",
     "Enumerator.new { |made| made << before.door.status }.next",
     "[1].lazy.map { before.door.status }.first",
     "Hash.new { before.door.status }[:none]"].each do |read|
      assert_no_answer(check(format(FLOW_OF_TWO, ensures: "require LATE if (#{read}) == :open\ntrue")))
    end
  end

  # What another module's read answers is computed for each status, though the rule never asks for that aggregate.
  def test_what_another_modules_read_answers_from_each_status
    assert_no_answer(check(<<~RUBY))
      module Other
        extend Pinky::BoundedContext
        exposes :look
        exposes :swing, to: :flows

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

          def shown
            require LATE if status == :open
            1
          end
        end

        class Look < Pinky::Operation
          reads Door
          answers shown: Integer
        end

        class Swing < Pinky::Operation
          changes Door
          emits Moved
          def decide(_door, _input) = [Moved.new]
        end
      end

      class Both < Pinky::Flow
        part Other::Swing
        ensures("fine") { |_before, _after, _input| true }
      end
    RUBY
  end

  # Not covered: a walk doesn't follow code that starts a thread, and nothing that it would load is heard.
  def test_a_file_that_another_thread_requires_is_not_seen
    ensures = "Thread.new { require LATE if before.door.status == :open }.join\ntrue"

    assert_equal ["proved", ""], check(format(FLOW_OF_TWO, ensures:))
  end

  # The paths of one walk are counted, and a walk that is left at the limit takes proved away, with the reason.
  def test_a_walk_that_is_left_at_the_limit_of_paths
    before = "walk = Pinky::Internal::Prover::Exploration\nwalk.send(:remove_const, :MAX_PATHS)\nwalk.const_set(:MAX_PATHS, 3)\n" \
             "walk.singleton_class.prepend(Module.new { def paths(*unknowns, **, &code) = super(*unknowns, max_paths: 3, &code) })"
    said = check(format(FLOW_OF_TWO, ensures: <<~RUBY), before:, reasons: true)
      require LATE if [before.door.status, before.gate.status, after.door.status, after.gate.status] == [:open, :up, :open, :up]
      true
    RUBY

    assert_equal "searched", said.first
    assert_match(/Not proved: Shop::Both has more than the 3 paths that one walk follows/, said.join("\n"))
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

  def check(more, before: "", reasons: false)
    Dir.mktmpdir do |folder|
      late = File.join(folder, "late.rb")
      File.write(late, "Table::ROWS[:a] = -1\n")
      File.write(File.join(folder, "app.rb"), format(APP, more: more.gsub("LATE", late.inspect), before:))
      out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), File.join(folder, "app.rb"))
      assert_predicate status, :success?, err
      out.lines(chomp: true).then { |said| reasons ? said : said.first(2) }
    end
  end
end
