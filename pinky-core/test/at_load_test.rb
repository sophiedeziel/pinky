# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky"
require_relative "support/misdeclared"

# An operation that changes or creates and has no emits or no decide is refused as its class body ends (#116).
class AtLoadTest < Minitest::Test
  include Misdeclared

  class Pass < Pinky::Aggregate
  end

  class Passed < Pinky::Event
  end

  def declare(source) = eval(source, TOPLEVEL_BINDING.dup, "app.rb", 1)

  def operation(name, body) = declare("class #{name} < Pinky::Operation\n  #{body}\nend\n")

  def test_an_operation_that_acts_names_its_events_as_it_loads
    %w[creates changes].each do |verb|
      error = assert_misdeclared { operation("Silent#{verb}", "#{verb} AtLoadTest::Pass\n  def decide(*) = []") }
      assert_equal "Silent#{verb} names no event.\nNext: add emits, with every event decide may give.", error.message
      assert error.backtrace.first.start_with?("app.rb:4:"), error.backtrace.first
      assert_nil error.cause
    end
    assert_empty ObjectSpace.each_object(TracePoint).select(&:enabled?)
  end

  ACTS = "changes AtLoadTest::Pass\n  emits AtLoadTest::Passed\n  "

  def test_an_operation_that_acts_has_a_decide_as_it_loads
    error = assert_misdeclared { operation("Undecided", "#{ACTS}def self.helper = 1\n  def describe = 1") }
    assert_equal "Undecided has no decide.\nNext: define decide, which gives the events that happen.", error.message
    assert error.backtrace.first.start_with?("app.rb:6:"), error.backtrace.first
    assert_nil error.cause
  end

  def test_a_misspelled_decide_is_named_at_its_line
    { "decid" => "def decid(*) = []", "decide_" => "def decide_(*) = []", "desicde" => "private def desicde(*) = []" }
      .each do |typo, line|
        error = assert_raises(ArgumentError) { operation("Misspelled#{typo.length}#{typo[2]}", "#{ACTS}#{line}") }
        assert_match(/has no decide, but defines #{typo} at app\.rb:4\. Did you mean decide\?\nNext: rename #{typo} to decide\.\z/,
                     error.message)
        assert error.backtrace.first.start_with?("app.rb:4"), error.backtrace.first
        assert_nil error.cause
      end
    assert_empty ObjectSpace.each_object(TracePoint).select(&:enabled?)
  end

  def test_a_read_needs_none
    operation("Reading", "reads AtLoadTest::Pass")
  end

  # The body's own error is the one to read, and what a body rescues itself is no error.
  def test_an_error_in_the_body_is_not_replaced
    error = assert_raises(ArgumentError) { operation("Mistyped", "changes AtLoadTest::Pass\n  emts Object") }
    assert_match(/has no keyword emts/, error.message)
    assert_raises(NameError) { operation("Unknown", "changes AtLoadTest::Pass\n  Missing") }
    error = assert_misdeclared { operation("Rescuing", "changes AtLoadTest::Pass\n  Integer('x') rescue nil") }
    assert_match(/names no event/, error.message)
    assert_empty ObjectSpace.each_object(TracePoint).select(&:enabled?)
  end

  # No `class` line, so no end to see: its first use refuses it, as before.
  def test_a_class_made_by_class_new_waits_for_its_first_use
    made = Class.new(Pinky::Operation) { changes Pass }
    assert_misdeclared { Pinky::Internal.call(made, {}) }
  end

  # A plain `require`, with nothing that loads the app for Pinky.
  def test_a_required_file_is_refused_as_it_loads
    Dir.mktmpdir("pinky-emits") do |folder|
      folder = File.realpath(folder)
      File.write("#{folder}/operation.rb", "class Pass < Pinky::Aggregate\nend\nclass DeletePass < Pinky::Operation\n  changes Pass\nend\n")
      File.write("#{folder}/app.rb", "require \"pinky\"\nrequire_relative \"operation\"\nputs \"loaded\"\n")
      out, err, status = Open3.capture3(RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "#{folder}/app.rb")

      refute status.success?
      assert_empty out
      assert err.start_with?("#{folder}/operation.rb:5:"), err
      assert_includes err, "DeletePass names no event. (ArgumentError)\nNext: add emits, with every event decide may give.\n"
      refute_match(/NameError|NoMethodError/, err)
    end
  end

  def test_a_misspelled_decide_in_a_required_file_is_refused_as_it_loads
    Dir.mktmpdir("pinky-decide") do |folder|
      folder = File.realpath(folder)
      File.write("#{folder}/operation.rb", "class Pass < Pinky::Aggregate\nend\nclass Done < Pinky::Event\nend\n" \
                                           "class DeletePass < Pinky::Operation\n  changes Pass\n  emits Done\n" \
                                           "  def decid(*) = []\nend\n")
      File.write("#{folder}/app.rb", "require \"pinky\"\nrequire_relative \"operation\"\nputs \"loaded\"\n")
      out, err, status = Open3.capture3(RbConfig.ruby, "-I", File.expand_path("../lib", __dir__), "#{folder}/app.rb")

      refute status.success?
      assert_empty out
      assert err.start_with?("#{folder}/operation.rb:8:"), err
      refute_includes err, "pinky/internal"
      assert_includes err, "DeletePass has no decide, but defines decid at #{folder}/operation.rb:8. " \
                           "Did you mean decide? (ArgumentError)\nNext: rename decid to decide.\n"
      refute_match(/NameError|NoMethodError/, err)
    end
  end
end
