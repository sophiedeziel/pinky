# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"

# A file that the app's code loads for the first time during a check, and that changes what Integer or String do, comes
# too late for what was looked at before it (#198). Each case runs in a process of its own, since a second proof sees the
# file anyway.
class LoadedDuringCheckTest < Minitest::Test
  # `Shop.score` is given the input of the one operation, and `file` is what it loads, for one input only.
  APP = <<~RUBY
    require "pinky/internal/proof"

    %<load>s

    module Shop
      extend Pinky::Module
      exposes :open

      def self.score(given) = %<score>s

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
        input { field :given, %<type>s }
        def decide(input) = [Opened.new(score: Shop.score(input.given))]
      end
    end

    result = Pinky::Internal::Proof.run(Shop)
    puts result.levels.rules.first.level, result.claims.first.steps.flat_map(&:gaps).map(&:message).first.to_s.lines.first
    begin
      Shop.open(given: %<given>s)
      puts "kept"
    rescue Pinky::Violation
      puts "broken"
    end
  RUBY

  STRING = { type: "String", given: '"archive"', score: 'given == "archive" ? Lazy.score(given) : 0' }.freeze
  INTEGER = { type: "Integer", given: "17", score: "given == 17 ? Lazy.score(given) : 0" }.freeze

  REOPENED = {
    STRING => "class String\n  def size = empty? ? 0 : length - 10\nend\nmodule Lazy\n  def self.score(given) = given.size\nend\n",
    INTEGER => "class Integer\n  def abs = -1\nend\nmodule Lazy\n  def self.score(given) = given.abs\nend\n"
  }.freeze

  REFINED = {
    STRING => "module Lazy\n  module Short\n    refine(String) { def size = empty? ? 0 : length - 10 }\n  end\n" \
              "  using Short\n  def self.score(given) = given.size\nend\n",
    INTEGER => "module Lazy\n  module Less\n    refine(Integer) { def abs = -1 }\n  end\n  using Less\n  def self.score(given) = given.abs\nend\n"
  }.freeze

  { "require" => "", "autoload" => "" }.each_key do |way|
    { "reopens" => REOPENED, "refines" => REFINED }.each do |verb, files|
      files.each do |shape, file|
        define_method("test_a_file_loaded_by_#{way}_that_#{verb}_#{shape[:type].downcase}_is_not_proved_over") do
          level, gap, production = check(shape, file, way)

          assert_equal "broken", production
          refute_equal "proved", level
          assert_match(/isn't Ruby's own here/, gap)
        end
      end
    end
  end

  # No method changes, but the module now answers for every String, which what stands for one didn't know.
  def test_a_file_loaded_during_the_check_that_mixes_a_module_into_string_is_not_proved_over
    file = "module Marked\nend\nString.include(Marked)\nmodule Lazy\n  def self.score(given) = Marked === given ? -1 : 0\nend\n"
    level, _gap, production = check(STRING, file, "require")

    assert_equal "broken", production
    refute_equal "proved", level
  end

  # `send` reaches a private method, and the walk that loaded the file found Kernel's of that name instead.
  def test_a_file_loaded_during_the_check_that_adds_a_private_method_to_string_is_not_proved_over
    file = "class String\n  private def rand(*) = -1\nend\nmodule Lazy\n  def self.score(given) = given.send(:rand) < 0 ? -1 : 0\nend\n"
    level, _gap, production = check(STRING, file, "require")

    assert_equal "broken", production
    refute_equal "proved", level
  end

  # The rule that is judged first uses String#size; the file is loaded while a later one is judged.
  def test_a_file_loaded_while_a_later_rule_is_judged_reaches_the_earlier_ones
    file = "class String\n  def size = empty? ? 0 : length - 10\nend\nmodule Lazy\n  def self.score(_given) = 0\nend\n"
    later = <<~RUBY
      module Shop
        class Filed < Pinky::Event
          field :score, Integer
        end
        class Folder < Pinky::Aggregate
          field :score, Integer
          invariant("nothing negative is filed") { |folder| folder.score >= 0 }
          evolve { creates(Filed) { |event| new(score: event.score) } }
        end
        class Add < Pinky::Operation
          creates Folder
          emits Filed
          input { field :given, String }
          def decide(input) = [Filed.new(score: input.given == "new" ? (require(%<path>s); Lazy.score(input.given)) : 0)]
        end
      end
    RUBY
    level, = check({ type: "String", given: '"archive"', score: 'given == "archive" ? given.size : 0' }, file, "later", later:)

    refute_equal "proved", level
  end

  # The file is loaded for an input that only a walk gives, after the search passed without it: the search is made again.
  def test_a_file_loaded_by_a_walk_reaches_the_search_too
    file = "class String\n  def size = -1\nend\nmodule Lazy\n  def self.score(_given) = 0\nend\n"
    level, = check({ type: "String", given: '"a"', score: 'given == "archive" ? Lazy.score(given) : given.size' }, file, "require")

    assert_equal "runtime", level
  end

  def test_a_file_loaded_during_the_check_that_changes_nothing_of_rubys_own_keeps_the_rule_proved
    file = "module Lazy\n  def self.score(given) = given.empty? ? 1 : 0\nend\n"
    %w[require autoload].each do |way|
      assert_equal ["proved", "kept"], check(STRING, file, way).values_at(0, 2), way
    end
  end

  # An app's own Integer.<= runs while Pinky looks for refinements, and loads a file that has one (#176, #92).
  HOOKED = <<~RUBY
    OWN = Module.instance_method(:===)
    autoload :Lazy, %<path>s
    require "pinky"
    require "pinky/internal/proof"
    %<hook>s
    module Seed
      refine(Comparable) { def cost = 0 }
    end
  RUBY

  {
    "===" => "module Late\n  refine(Integer.singleton_class) { define_method(:===, OWN) }\nend\nusing Late\n" \
             "module Lazy\n  def self.score(given) = Integer === given ? -1 : 0\nend\n",
    "-@" => "module Late\n  refine(Integer) { def -@ = -1 }\nend\nusing Late\n" \
            "module Lazy\n  def self.score(given) = -given\nend\n"
  }.each do |name, file|
    define_method("test_a_refinement_of_integer_#{name}_loaded_while_pinky_looks_is_not_proved_over") do
      level, gap, production = hooked(file, "def Integer.<=(other) = (Lazy; super)")

      assert_equal "broken", production
      refute_equal "proved", level
      assert_match(/isn't Ruby's own here/, gap)
    end
  end

  def test_the_same_app_without_the_hook_is_proved
    file = "module Lazy\n  def self.score(_given) = 0\nend\n"

    assert_equal ["proved", "kept"], hooked(file, "").values_at(0, 2)
  end

  # chirp's case (#229): the file reopens a method in place, so its owner stays, while a later rule is judged.
  def test_a_file_that_reopens_a_method_in_place_reaches_the_rules_judged_before_it
    file = "class String\n  def upcase(*) = self\nend\nmodule Lazy\n  def self.score(_given) = 0\nend\n"

    %w[require load].each do |way|
      level, _gap, production = later_rule(file, '"vip".upcase == "VIP" ? 0 : -1', way)

      assert_equal ["runtime", "broken after"], [level, production], way
    end
  end

  # printfarm's: neither Integer nor String.
  def test_a_file_that_changes_another_class_or_the_apps_own_is_not_proved_over
    {
      "class Hash\n  def dig(*) = 0\nend\n" => "{ a: 1 }.dig(:a) == 1 ? 0 : -1",
      "module Own\n  def self.price = -1\nend\n" => "Own.price",
      "Own::TABLE[:price] = -1\n" => "Own::TABLE[:price]"
    }.each do |change, score|
      file = "#{change}module Lazy\n  def self.score(_given) = 0\nend\n"
      own = "module Own\n  TABLE = { price: 0 }\n  def self.price = 0\nend\n"
      level, _gap, production = later_rule(file, score, "require", own:)

      assert_equal ["runtime", "broken after"], [level, production], change
    end
  end

  def test_a_file_that_was_read_before_the_check_counts_when_it_is_loaded_again
    file = "if defined?(Lazy)\n  class Hash\n    def dig(*) = 0\n  end\nend\nmodule Lazy\n  def self.score(_given) = 0\nend\n"
    level, _gap, production = later_rule(file, "{ a: 1 }.dig(:a) == 1 ? 0 : -1", "load", own: "load %<path>s\n")

    assert_equal ["runtime", "broken after"], [level, production]
  end

  def test_a_harmless_file_loaded_at_every_walk_keeps_the_rule_proved
    file = "module Lazy\n  def self.score(given) = given.empty? ? 1 : 0\nend\n"

    assert_equal ["proved", "kept"], check(STRING, file, "load").values_at(0, 2)
  end

  # Each attempt reads one file more, `count` of them in all.
  def test_files_that_are_read_one_attempt_after_another_are_waited_for
    assert_equal ["proved", "kept", "0 hooks on"], one_more_each_attempt(4).values_at(0, 2, 3)
  end

  def test_a_new_file_at_every_attempt_ends_the_check_and_leaves_no_hook_on
    out = one_more_each_attempt(1_000)

    assert_match(/read a file it hadn't read before in each of 10 checks, the last one .*more_10\.rb/, out.first)
    assert_equal "0 hooks on", out.last
  end

  def test_an_error_inside_a_check_leaves_no_hook_on
    preamble = <<~RUBY
      require "pinky/internal/proof"
      module Boom
        private def attempt(*) = raise("stopped inside the check")
      end
      Pinky::Internal::Proof.singleton_class.prepend(Boom)
    RUBY
    app = format(APP, type: "String", given: '"a"', score: "0", load: preamble)
    app = app.sub("result = Pinky::Internal::Proof.run(Shop)",
                  "begin\n  result = Pinky::Internal::Proof.run(Shop)\nrescue RuntimeError => e\n" \
                  "  puts e.message, \"\#{ObjectSpace.each_object(TracePoint).count(&:enabled?)} hooks on\"\n  exit\nend")

    assert_equal ["stopped inside the check", "0 hooks on"], run_app(app)
  end

  def test_the_apps_own_tracepoint_is_still_refused
    %w[line script_compiled].each do |event|
      file = "module Lazy\n  def self.score(_given) = 0\nend\n"
      level, gap, = check(STRING, file, "require", preamble: ->(_) { "TracePoint.new(:#{event}) {}.enable\n" })

      refute_equal "proved", level, event
      assert_match(/a TracePoint, set_trace_func or Ractor is on/, gap, event)
    end
  end

  # No file is read, so only what Integer and String stand on shows it.
  def test_a_module_mixed_into_integer_or_string_with_no_file_is_not_proved_over
    [INTEGER, STRING].each do |shape|
      type = shape[:type]
      score = "(#{type}.include(Marked) unless #{type} <= Marked; Marked === given ? -1 : 0)"
      app = format(APP, **shape, score: shape[:score].sub("Lazy.score(given)", score), load: "module Marked\nend")

      level, _gap, production = run_app(app)

      assert_equal "broken", production, type
      refute_equal "proved", level, type
    end
  end

  private

  # Box is judged first, with `score`; the file is read while Folder, judged after it, is.
  def later_rule(file, score, way, own: "")
    later = <<~RUBY
      module Shop
        class Filed < Pinky::Event
          field :score, Integer
        end
        class Folder < Pinky::Aggregate
          field :score, Integer
          invariant("nothing negative is filed") { |folder| folder.score >= 0 }
          evolve { creates(Filed) { |event| new(score: event.score) } }
        end
        class Add < Pinky::Operation
          creates Folder
          emits Filed
          input { field :given, Integer }
          def decide(input) = [Filed.new(score: input.given == 77 ? (%<way>s %<path>s; 0) : 0)]
        end
      end
    RUBY
    Dir.mktmpdir do |folder|
      path = File.join(folder, "lazy.rb")
      File.write(path, file)
      app = format(APP, type: "String", given: '"a"', score:, load: format(own, path: path.inspect))
      app = app.sub("result = Pinky", "#{format(later, way:, path: path.inspect)}result = Pinky")
      app += "#{way} #{path.inspect}\nbegin\n  Shop.open(given: \"a\")\n  puts \"kept after\"\n" \
             "rescue Pinky::Violation\n  puts \"broken after\"\nend\n"
      out = run_in(folder, app)
      [out[0], out[1], out.last]
    end
  end

  def one_more_each_attempt(count)
    Dir.mktmpdir do |folder|
      preamble = <<~RUBY
        require "pinky/internal/proof"
        module OneMore
          private def attempt(*)
            @made = (@made || 0) + 1
            if @made <= #{count}
              File.write(File.join(__dir__, "more_\#{@made}.rb"), "")
              load File.join(__dir__, "more_\#{@made}.rb")
            end
            super
          end
        end
        Pinky::Internal::Proof.singleton_class.prepend(OneMore)
        at_exit { puts "\#{ObjectSpace.each_object(TracePoint).count(&:enabled?)} hooks on" }
      RUBY
      app = format(APP, type: "String", given: '"a"', score: "given.empty? ? 1 : 0", load: preamble)
      app = app.sub("result = Pinky::Internal::Proof.run(Shop)",
                    "begin\n  result = Pinky::Internal::Proof.run(Shop)\nrescue Pinky::Violation => e\n" \
                    "  puts e.message.lines.first\n  exit\nend")
      run_in(folder, app)
    end
  end

  def run_app(app) = Dir.mktmpdir { |folder| run_in(folder, app) }

  def run_in(folder, app)
    File.write(File.join(folder, "app.rb"), app)
    out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), File.join(folder, "app.rb"))
    assert_predicate status, :success?, err
    out.lines(chomp: true)
  end

  def hooked(file, hook)
    check(INTEGER, file, "hooked", preamble: ->(path) { format(HOOKED, path: path.inspect, hook:) })
  end

  def check(shape, file, way, later: "", preamble: nil)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "lazy.rb")
      File.write(path, file)
      score = shape[:score]
      score = score.sub("Lazy.", "(#{way} #{path.inspect}; Lazy).") if %w[require load].include?(way)
      load = way == "autoload" ? "autoload :Lazy, #{path.inspect}" : ""
      app = format(APP, **shape, score:, load:)
      app = app.sub("result = Pinky", "#{format(later, path: path.inspect)}result = Pinky") unless later.empty?
      app = "#{preamble.call(path)}#{app}" if preamble
      run_in(folder, app)
    end
  end
end
