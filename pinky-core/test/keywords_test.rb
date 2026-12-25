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

  def test_a_keyword_without_arguments
    assert_typo "requirs", "requires", "Operation", "requirs"
  end

  def test_a_block_of_the_body
    error = assert_raises(ArgumentError) { declare("class TypoInput < Pinky::Operation\n  input { feild :rides, Integer }\nend\n") }
    assert_match(/the input of TypoInput has no keyword feild, at app\.rb:2\. Did you mean field\?/, error.message)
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
end
