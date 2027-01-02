# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky"

# A misspelled keyword gets Pinky's message, with the closest keyword. Any other unknown name stays Ruby's own error.
class KeywordsTest < Minitest::Test
  # Ruby takes no `class` inside a method, so each app's line is evaluated as the lines of a file called app.rb.
  def declare(source) = eval(source, TOPLEVEL_BINDING.dup, "app.rb", 1)

  def assert_typo(typo, meant, base, line)
    error = assert_raises(ArgumentError) { declare("class Typo#{base} < Pinky::#{base}\n\n  #{line}\nend\n") }
    assert_match(/Typo#{base} has no keyword #{typo}, at app\.rb:3\. Did you mean #{meant}\?\nNext: write #{meant}\.\z/,
                 error.message)
    assert error.backtrace.first.start_with?("app.rb:3:"), error.backtrace.first
    assert_nil error.cause
  end

  def test_each_dsl_class_names_its_closest_keyword
    assert_typo "changs", "changes", "Operation", "changs Object"
    assert_typo "invarient", "invariant", "Aggregate", "invarient 'a sentence'"
    assert_typo "feild", "field", "Event", "feild :rides, Integer"
    assert_typo "prat", "part", "Flow", "prat Object"
    assert_typo "wher", "where", "Listing", "wher { true }"
  end

  def test_a_module_names_its_closest_keyword
    { "expose" => "exposes", "exposs" => "exposes" }.each do |typo, meant|
      error = assert_raises(ArgumentError) { declare("module Typo#{typo}\n  extend Pinky::BoundedContext\n  #{typo} :add\nend\n") }
      assert_match(/Typo#{typo} has no keyword #{typo}, at app\.rb:3\. Did you mean #{meant}\?\nNext: write #{meant}\.\z/,
                   error.message)
      assert error.backtrace.first.start_with?("app.rb:3:"), error.backtrace.first
      assert_nil error.cause
    end
  end

  # A module's own methods, its calls, and a plain module are none of this.
  def test_what_is_no_typo_in_a_module_stays_as_it_was
    declare(<<~RUBY)
      module Kept
        extend Pinky::BoundedContext
        def self.newest_first(rows) = rows.reverse
        @ordered = newest_first([1, 2])
      end
      module Plain
        def self.run = expose
      end
    RUBY
    kept = TOPLEVEL_BINDING.eval("Kept")

    assert_equal [2, 1], kept.newest_first([1, 2])
    error = assert_raises(NoMethodError) { declare("module Kept\n  follower_count 1\nend\n") }
    assert error.backtrace.first.start_with?("app.rb:2:"), error.backtrace.first
    assert_raises(NoMethodError) { kept.expose }
    assert_raises(NameError) { declare("Plain.run") }
    assert_raises(NoMethodError) { declare("module Plain\n  expose :add\nend\n") }
  end

  def test_a_keyword_without_arguments
    assert_typo "requirs", "requires", "Operation", "requirs"
  end

  def test_a_block_of_the_body
    error = assert_raises(ArgumentError) { declare("class TypoInput < Pinky::Operation\n  input { feild :rides, Integer }\nend\n") }
    assert_match(/the input of TypoInput has no keyword feild, at app\.rb:2\. Did you mean field\?/, error.message)
  end

  def test_a_line_of_a_machine_or_an_evolve
    { "machine(:status, refusal: :no) { onn Object }" => ["the machine status", "onn", "on"], "evolve { create(Object) { } }" => ["the evolve of TypoLine", "create", "creates"],
      "evolve { onn Object }" => ["the evolve of TypoLine", "onn", "on"] }.each do |line, (place, typo, meant)|
      error = assert_raises(ArgumentError) { declare("class TypoLine < Pinky::Aggregate\n\n  #{line}\nend\n") }
      assert_match(/\A#{place} has no keyword #{typo}, at app\.rb:3\. Did you mean #{meant}\?\nNext: write #{meant}\.\z/, error.message)
      assert error.backtrace.first.start_with?("app.rb:3:"), error.backtrace.first
      Object.send(:remove_const, :TypoLine)
    end
    assert_raises(NoMethodError) { declare("class FarLine < Pinky::Aggregate\n  machine(:status, refusal: :no) { transition Object }\nend\n") }
    declare("class RightLine < Pinky::Aggregate\n  class Made < Pinky::Event; end\n  machine(:status, refusal: :no) { on Made, to: :open }\n  evolve { creates(Made) { new } }\nend\n")
  end

  def test_a_name_close_to_no_keyword_stays_ruby_s_error
    error = assert_raises(NoMethodError) { declare("class Validating < Pinky::Operation\n  validates :rides\nend\n") }
    assert_match(/\Aundefined method .validates. for class Validating\z/, error.message)
    assert error.backtrace.first.start_with?("app.rb:2:"), error.backtrace.first
    assert_raises(NameError) { declare("class Naming < Pinky::Operation\n  whatever\nend\n") }
  end

  # A keyword of a listing is none of an operation's.
  def test_each_class_has_its_own_keywords
    assert_raises(NoMethodError) { declare("class Filtering < Pinky::Operation\n  wher { true }\nend\n") }
  end

  def test_outside_a_class_body_it_stays_ruby_s_error
    assert_raises(NoMethodError) { Pinky::Operation.changs(Object) }
    declare("class Later < Pinky::Operation\n  requires('a', refusal: :no) { Pinky::Operation.changs(Object) }\nend\n")
    assert_raises(NoMethodError, &TOPLEVEL_BINDING.eval("Later").guards.first.condition)
  end

  # A plain `ruby app.rb` prints the message itself, and nothing of Ruby's under it.
  def test_plain_ruby_prints_the_same_message
    Dir.mktmpdir("pinky-typo") do |folder|
      app = "#{File.realpath(folder)}/app.rb"
      File.write(app, "require \"pinky\"\nclass DeletePost < Pinky::Operation\n  changs Object\n\n  emits Object\nend\n")
      _, err, status = Open3.capture3(RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), app)

      refute status.success?
      assert_includes err, "DeletePost has no keyword changs, at #{app}:3. Did you mean changes? (ArgumentError)\n" \
                           "Next: write changes.\n"
      assert err.start_with?("#{app}:3:"), err
      refute_match(/NameError|NoMethodError/, err)
    end
  end

  def test_plain_ruby_prints_the_same_message_for_a_module_s_file
    Dir.mktmpdir("pinky-typo") do |folder|
      app = "#{File.realpath(folder)}/app.rb"
      File.write(app, "require \"pinky\"\nmodule Tasks\n  extend Pinky::BoundedContext\n  expose :add_task\nend\n")
      _, err, status = Open3.capture3(RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), app)

      refute status.success?
      assert err.start_with?("#{app}:4:"), err
      assert_includes err, "Tasks has no keyword expose, at #{app}:4. Did you mean exposes? (ArgumentError)\n" \
                           "Next: write exposes.\n"
      refute_match(/NameError|NoMethodError/, err)
    end
  end
end
