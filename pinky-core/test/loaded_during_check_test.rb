# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "support/plain_ruby"

# A file that the app's code reads for the first time during a check comes too late for what was looked at before it, so
# the check gives no answer (#198, #229). Each case runs in a process of its own, since a second proof sees the file
# anyway.
class LoadedDuringCheckTest < Minitest::Test
  # `Shop.score` is given the input of the one operation, and `file` is what it loads, for one input only.
  APP = <<~RUBY
    require "pinky/internal/proof"

    %<load>s

    module Shop
      extend Pinky::BoundedContext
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
    levels = result.levels
    puts levels.rules.first.level
    puts levels.unsteady&.reason || result.claims.first.steps.flat_map(&:gaps).map(&:message).first.to_s.lines.first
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
    define_method("test_a_refinement_of_integer_#{name}_loaded_while_pinky_looks_leaves_no_answer") do
      assert_no_answer(hooked(file, "def Integer.<=(other) = (Lazy; super)"))
    end
  end

  def test_the_same_app_without_the_hook_is_proved
    file = "module Lazy\n  def self.score(_given) = 0\nend\n"

    assert_equal ["proved", "kept"], hooked(file, "require %<path>s").values_at(0, 2)
  end

  { "require" => "", "autoload" => "" }.each_key do |way|
    { "reopens" => REOPENED, "refines" => REFINED }.each do |verb, files|
      files.each do |shape, file|
        define_method("test_a_file_loaded_by_#{way}_that_#{verb}_#{shape[:type].downcase}_leaves_no_answer") do
          assert_no_answer(check(shape, file, way))
        end
      end
    end
  end

  # No method changes, but the module now answers for every String, which what stands for one didn't know.
  def test_a_file_that_mixes_a_module_into_string_leaves_no_answer
    file = "module Marked\nend\nString.include(Marked)\nmodule Lazy\n  def self.score(given) = Marked === given ? -1 : 0\nend\n"

    assert_no_answer(check(STRING, file, "require"))
  end

  # The rule that is judged first uses String#upcase, which a later rule's walk reopens in place (#229).
  def test_a_file_loaded_while_a_later_rule_is_judged_reaches_the_earlier_ones
    file = "class String\n  def upcase(*) = self\nend\nmodule Lazy\n  def self.score(_given) = 0\nend\n"

    %w[require load].each do |way|
      level, reason, production = later_rule(file, '"vip".upcase == "VIP" ? 0 : -1', way)

      assert_equal ["runtime", "broken after"], [level, production], way
      assert_match(/it read .*lazy\.rb while it ran/, reason, way)
    end
  end

  # printfarm's: neither Integer nor String. The last two repair a rule that was broken, so a second check would pass.
  def test_a_file_that_changes_another_class_or_the_apps_own_leaves_no_answer
    own = "module Own\n  TABLE = { price: 0, vip: -1 }\n  def self.price = 0\nend\n"
    {
      ["class Hash\n  def dig(*) = 0\nend\n", "{ a: 1 }.dig(:a) == 1 ? 0 : -1"] => "require",
      ["module Own\n  def self.price = -1\nend\n", "Own.price"] => "require",
      ["Own::TABLE[:vip] = 5\n", "Own::TABLE[:vip]"] => "require",
      ["module Own\n  Extra = 1\nend\n", "defined?(Own::Extra) ? 0 : -1"] => "require"
    }.each do |(change, score), way|
      level, reason, = later_rule("#{change}module Lazy\n  def self.score(_given) = 0\nend\n", score, way, own:)

      assert_equal "runtime", level, change
      assert_match(/it read .*lazy\.rb while it ran/, reason, change)
    end
  end

  def test_a_table_repaired_by_a_file_that_every_call_loads_leaves_no_answer
    own = "module Own\n  TABLE = { vip: -1 }\nend\n"
    file = "Own::TABLE[:vip] = 5\nmodule Lazy\n  def self.score(_given) = 0\nend\n"
    later = later_rule(file, "Own::TABLE[:vip]", "require", own:, at: "true")

    assert_equal "runtime", later[0]
    assert_match(/it read .*lazy\.rb while it ran/, later[1])
  end

  # No file is read: the code would mix a module into String and repair the table. The walk stops before it does either, so
  # the table is still broken, and nothing reads proved (#337).
  def test_a_change_to_string_stops_the_walk_before_it_repairs_a_table
    own = "module Own\n  TABLE = { vip: -1 }\nend\nmodule Marked\nend\n"
    score = "Own::TABLE[:vip]"
    change = "(String.include(Marked); Own::TABLE[:vip] = 5; 0)"
    level, _, after = later_rule("", score, "require", own:, work: change)

    assert_equal ["runtime", "broken after"], [level, after]
  end

  def test_a_file_that_was_read_before_the_check_counts_when_it_is_loaded_again
    file = "if defined?(Lazy)\n  class Hash\n    def dig(*) = 0\n  end\nend\nmodule Lazy\n  def self.score(_given) = 0\nend\n"
    level, reason, = later_rule(file, "{ a: 1 }.dig(:a) == 1 ? 0 : -1", "load", own: "load %<path>s\n")

    assert_equal "runtime", level
    assert_match(/it read .*lazy\.rb while it ran/, reason)
  end

  # No exemption: what a file changes isn't asked. Required where the app loads its code, the rule is proved.
  def test_a_harmless_file_leaves_no_answer_until_the_app_requires_it
    file = "module Lazy\n  def self.score(given) = given.empty? ? 1 : 0\nend\n"

    %w[require autoload load].each { |way| assert_no_answer(check(STRING, file, way), broken: false) }
    required = check(STRING, file, "require", preamble: ->(path) { "require #{path.inspect}\n" })
    assert_equal ["proved", "kept"], required.values_at(0, 2)
  end

  # printfarm's (#229): Pinky follows an autoload written inside a module, and its file repairs a table. The search came
  # first, so the break is still shown.
  def test_a_file_that_pinky_autoloads_leaves_no_answer
    { "Own::TABLE[:vip] = 5\n" => "-1 to 5", "" => "harmless" }.each do |change, kind|
      said = autoloaded("#{change}module Shop::Part\nend\n")

      assert_equal "runtime", said[0], kind
      assert_match(/it read .*part\.rb while it ran/, said[1], kind)
      assert_equal "[:violation]", said[2], kind
    end
  end

  def test_the_same_app_without_the_autoload_has_an_answer
    said = autoloaded(nil)

    assert_equal ["runtime", "nil", "[:violation]"], [said[0], said[1], said[2]]
  end

  def test_an_unconfirmed_counterexample_stays_when_there_is_no_answer
    ["", ", accept: :searched, because: \"sampled\""].each do |accept|
      app = <<~RUBY
        require "pinky/internal/proof"
        module Shop
          extend Pinky::BoundedContext
          exposes :open, :move
          class Opened < Pinky::Event; end
          class Moved < Pinky::Event; field :n, Integer; end
          class Box < Pinky::Aggregate
            field :n, Integer
            invariant("below a hundred"#{accept}) { |box| box.n < 100 }
            evolve do
              creates(Opened) { new(n: 0) }
              on(Moved) { |box, event| box.with(n: event.n) }
            end
          end
          class Open < Pinky::Operation
            creates Box
            emits Opened
            def decide(_input) = [Opened.new]
          end
          class Move < Pinky::Operation
            changes Box
            emits Moved
            def decide(box, _input) = [Moved.new(n: box.n == 50 ? 200 : (require("zlib"); box.n))]
          end
        end
        levels = Pinky::Internal::Proof.run(Shop).levels
        puts !levels.unsteady.nil?, levels.rules.first.problems.any? { |one| one.include?("200") || one.include?("n: 50") }
      RUBY

      assert_equal ["true", "true"], run_app(app), accept
    end
  end

  def test_no_rule_passes_in_a_check_with_no_answer_and_what_it_found_stays
    file = "module Lazy\n  def self.score(_given) = 0\nend\n"
    later = later_rule(file, "-1", "require", report: <<~RUBY)
      found = result.search.findings.first
      puts result.levels.pass?, result.levels.rules.map(&:level).uniq.inspect, result.claims.none?(&:proved?)
      puts found.run.replay.last.verdict, result.levels.rules.first.problems.first.lines.last
      puts result.claims.first.steps.flat_map(&:findings).map { |one| [one.kind, !one.run.nil?] }.inspect
    RUBY
    said = later.drop(2)

    assert_equal ["false", "[:runtime]", "true", "violation"], said.first(4)
    assert_match(/\ANext: require .*lazy\.rb where the app loads its code, with require_relative if it's the app's own file, so that production has it too/, said[4])
    assert_match(/\[\[:counterexample, true\]/, said[5])
  end

  # chirp's three, each of which fails without one part of what hears a file.
  def test_a_compiled_extension_that_is_read_late_leaves_no_answer
    score = 'given == "archive" ? (require "zlib"; -1) : 0'
    level, reason, = run_app(format(APP, type: "String", given: '"a"', score:, load: ""))

    assert_equal "runtime", level
    assert_match(/it read .*zlib.* while it ran/, reason)
  end

  def test_a_file_that_a_thread_loads_during_the_check_leaves_no_answer
    Dir.mktmpdir do |folder|
      path = File.join(folder, "lazy.rb")
      File.write(path, "module Lazy\nend\n")
      # The thread waits from before the check, and loads the file when the search first calls the code.
      load = "Thread.new { sleep 0.001 until $wanted; load #{path.inspect}; $done = true }"
      score = "(unless $done; $wanted = true; sleep 0.001 until $done; end; 0)"
      level, reason, = run_in(folder, format(APP, type: "String", given: '"a"', score:, load:))

      assert_equal "runtime", level
      assert_match(/it read .*lazy\.rb while it ran/, reason)
    end
  end

  def test_an_eval_under_a_new_file_name_each_time_is_no_file_read
    score = '(eval("0", nil, "made_#{$made = $made.to_i + 1}.rb"); given.empty? ? 1 : 0)'

    assert_equal ["proved", "kept"], run_app(format(APP, type: "String", given: '"a"', score:, load: "")).values_at(0, 2)
  end

  # chirp's (#229): the lines that a person reads keep what broke the rule, also a message of the app's own that starts as
  # the sentence about the level does. That sentence goes: the rule no longer has that level.
  def test_what_broke_a_rule_stays_in_its_problems_when_there_is_no_answer
    { "-1" => /broke the rule "nonnegative score"/, 'raise(Pinky::Violation, "It is not the season.")' => /It is not the season/ }.each do |score, broke|
      later = later_rule("module Lazy\nend\n", score, "require", report: <<~RUBY)
        said = result.levels.rules.first.problems
        puts said.join(" ").tr("\\n", " "), said.any? { |one| one.start_with?("It is checked at runtime only") }
      RUBY

      assert_match(broke, later[2], score)
      assert_equal "false", later[3], score
    end
  end

  def test_the_apps_own_tracepoint_is_still_refused
    %w[line script_compiled].each do |event|
      app = "TracePoint.new(:#{event}) {}.enable\n#{format(APP, type: "String", given: '"a"', score: "0", load: "")}"
      level, gap, = run_app(app)

      refute_equal "proved", level, event
      assert_match(/a TracePoint, set_trace_func or Ractor is on/, gap, event)
    end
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

  # The search plays plain Ruby, where nothing stops at a change. By the first walk it is there for good, so only a look at
  # what Integer and String stand on, before the search and after the proof, shows it.
  def test_a_module_mixed_in_during_the_search_leaves_no_answer
    { "Integer" => INTEGER, "String" => STRING }.each do |type, shape|
      mixing = "(#{type}.include(Marked) unless #{type} <= Marked; 0)"
      app = format(APP, **shape, score: mixing, load: "module Marked\nend")
      level, reason, = run_app(app)
      twin, = run_app(format(APP, **shape, score: "0", load: "module Marked\nend"))

      assert_equal %w[runtime proved], [level, twin], type
      assert_match(/Integer or String changed while it ran, .* before that change/, reason, type)
    end
  end

  # No file is read. The walk stops at the change itself (#337).
  def test_a_module_mixed_into_integer_or_string_with_no_file_is_never_proved
    [INTEGER, STRING].each do |shape|
      type = shape[:type]
      score = "(#{type}.include(Marked) unless #{type} <= Marked; Marked === given ? -1 : 0)"
      app = format(APP, **shape, score: shape[:score].sub("Lazy.score(given)", score), load: "module Marked\nend")
      level, reason, production = run_app(app)

      assert_equal ["searched", "broken"], [level, production], type
      assert_match(/it changes what Integer, String or an id does while it runs \(include\)/, reason, type)
    end
  end

  # A call with a time limit runs in a child process (#398): a file that only such a call reads, a method that only it adds
  # to Integer, or a change that keeps any code from being followed, is still told. Only Pinky's tries without the guard reach this code. Its twin reads nothing.
  def test_a_file_read_or_a_change_made_where_only_a_call_with_a_time_limit_goes_leaves_no_answer
    {
      "a file" => ["(require %<path>s; 0)", /it read .*lazy\.rb while it ran/],
      "a method on Integer" => ["(Integer.class_eval { def lazy_score = 0 }; 0)", /Integer or String changed while it ran/],
      # Exploration.refusal: a method_added on Integer that hides a change, which changes no method of Integer itself.
      "a method_added that hides a change" => ["(Integer.define_singleton_method(:method_added, &:itself); 0)", /Integer or String changed while it ran/],
      "nothing" => ["0", nil]
    }.each do |kind, (work, reason)|
      Dir.mktmpdir do |folder|
        path = File.join(folder, "lazy.rb")
        File.write(path, "module Lazy\nend\n")
        app = format(APP, type: "Integer", given: "1", score: "0", load: "")
        guarded = "requires('given is at most 9', refusal: :big, next: 'Ask for less.') { |input| input.given <= 9 }\n" \
                  "        def decide(input) = [Opened.new(score: input.given > 9 ? #{format(work, path: path.inspect)} : 0)]"
        app = app.sub("def decide(input) = [Opened.new(score: Shop.score(input.given))]", guarded)
        level, said, = run_in(folder, app)

        if reason
          assert_equal "runtime", level, kind
          assert_match reason, said, kind
        else
          assert_equal "proved", level, kind
        end
      end
    end
  end

  private

  # A module that autoloads `file`, or nothing, and a rule that the app breaks until that file repairs its table.
  def autoloaded(file)
    Dir.mktmpdir do |folder|
      part = File.join(folder, "part.rb")
      File.write(part, file) if file
      own = "module Own\n  TABLE = { vip: -1 }\nend\n"
      app = format(APP, type: "String", given: '"a"', score: "Own::TABLE[:vip]", load: own)
      app = app.sub("exposes :open\n", "exposes :open\n  autoload :Part, #{part.inspect}\n") if file
      app = app.sub(/^result = Pinky.*\z/m, <<~RUBY)
        result = Pinky::Internal::Proof.run(Shop)
        puts result.levels.rules.first.level, result.levels.unsteady&.reason.inspect, result.search.findings.map(&:kind).inspect
      RUBY
      run_in(folder, app)
    end
  end

  def assert_no_answer(said, broken: true)
    level, reason, production = said

    assert_equal ["runtime", broken ? "broken" : "kept"], [level, production]
    assert_match(/it read .*lazy\.rb while it ran/, reason)
  end

  # Box is judged first, with `score`; the file is read, or `work` done, while Folder, judged after it, is.
  def later_rule(file, score, way, own: "", at: "input.given == 77", work: nil, report: "")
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
          def decide(input) = [Filed.new(score: %<at>s ? %<work>s : 0)]
        end
      end
    RUBY
    Dir.mktmpdir do |folder|
      path = File.join(folder, "lazy.rb")
      File.write(path, file)
      work ||= "(#{way} #{path.inspect}; 0)"
      app = format(APP, type: "String", given: '"a"', score:, load: format(own, path: path.inspect))
      app = app.sub("result = Pinky", "#{format(later, at:, work:)}result = Pinky")
      app = app.sub("begin\n  Shop.open", "#{report}begin\n  Shop.open") unless report.empty?
      app += "#{way} #{path.inspect}\nbegin\n  Shop.open(given: \"a\")\n  puts \"kept after\"\n" \
             "rescue Pinky::Violation\n  puts \"broken after\"\nend\n"
      out = run_in(folder, app)
      report.empty? ? [out[0], out[1], out.last] : out
    end
  end

  def run_app(app) = Dir.mktmpdir { |folder| run_in(folder, app) }

  def run_in(folder, app)
    File.write(File.join(folder, "app.rb"), app)
    out, err, status = Open3.capture3(PlainRuby::ENVIRONMENT, RbConfig.ruby, "-W0", "-I", File.expand_path("../lib", __dir__), File.join(folder, "app.rb"))
    assert_predicate status, :success?, err
    out.lines(chomp: true)
  end

  def hooked(file, hook)
    check(INTEGER, file, "hooked", preamble: ->(path) { format(HOOKED, path: path.inspect, hook: format(hook, path: path.inspect)) })
  end

  def check(shape, file, way, preamble: nil)
    Dir.mktmpdir do |folder|
      path = File.join(folder, "lazy.rb")
      File.write(path, file)
      score = shape[:score]
      score = score.sub("Lazy.", "(#{way} #{path.inspect}; Lazy).") if %w[require load].include?(way)
      load = way == "autoload" ? "autoload :Lazy, #{path.inspect}" : ""
      app = format(APP, **shape, score:, load:)
      app = "#{preamble.call(path)}#{app}" if preamble
      run_in(folder, app)
    end
  end
end
