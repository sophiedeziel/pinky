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

  private

  def hooked(file, hook)
    check(INTEGER, file, "hooked", preamble: ->(path) { format(HOOKED, path: path.inspect, hook:) })
  end

  def check(shape, file, way, later: "", preamble: nil)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "lazy.rb")
      File.write(path, file)
      score = shape[:score]
      score = score.sub("Lazy.", "(require #{path.inspect}; Lazy).") if way == "require"
      load = way == "autoload" ? "autoload :Lazy, #{path.inspect}" : ""
      app = format(APP, **shape, score:, load:)
      app = app.sub("result = Pinky", "#{format(later, path: path.inspect)}result = Pinky") unless later.empty?
      app = "#{preamble.call(path)}#{app}" if preamble
      File.write(File.join(folder, "app.rb"), app)
      out, err, status = Open3.capture3(RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), File.join(folder, "app.rb"))
      assert_predicate status, :success?, err
      out.lines(chomp: true)
    end
  end
end
