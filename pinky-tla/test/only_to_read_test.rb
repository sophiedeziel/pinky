# frozen_string_literal: true

require "minitest/autorun"
require "rubygems/package"
require_relative "support/exported"

# The module that stands in for Pinky's own while a spec is only read, until pnk spec brings the real one (#180).
class OnlyToReadTest < Minitest::Test
  include Exported

  STAND_IN = "#{TLA::Tools::ONLY_TO_READ}/#{TLA::Tools::PINKYS}.tla".freeze
  SPEC = <<~'TLA'
    ---- MODULE Words ----
    EXTENDS Integers, Pinky
    VARIABLE x
    Init == x = ""
    Next == UNCHANGED x
    One == ~Blank("a")
    Two == Sum([one \in {1} |-> one]) >= 0 /\ Count({1}) >= 0
    Three == NotCompared("why", x = "") /\ NotFollowed("app/x.rb:1", TRUE)
    ====
  TLA

  def stand_in(java) = TLA::Tools.new(java, library: TLA::Tools::ONLY_TO_READ)

  def test_a_spec_with_each_of_the_words_is_read
    java = real_java
    read = TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: stand_in(java))).read(write("Words.tla", SPEC))
    words = read.root.definitions.flat_map { |one| operators(one.body) }

    assert_equal %w[Blank Count NotCompared NotFollowed Sum], words.grep(/\A[A-Z]\w+[a-z]\z/).sort
  end

  # Whatever it answered would be wrong: it doesn't know what a word means.
  def test_tlc_never_answers_with_it
    java = real_java
    spec = write("Words.tla", SPEC)
    %w[One Two Three].each do |rule|
      config = write("Words.cfg", "INIT Init\nNEXT Next\nCHECK_DEADLOCK FALSE\nINVARIANT #{rule}\n")
      message = assert_no_answer(/only for reading a spec/) { TLA::TLC.new(java, tools: stand_in(java)).check(spec, config:, timeout: 60) }
      assert_match(/no answer/, message, rule)
    end
  end

  def test_nothing_takes_it_by_itself
    assert_nil TLA::Tools.new(pretend("exit 1")).library
  end

  # The tests have a module of their own for TLC. A word that only one of them had would be read, and never checked.
  def test_it_has_the_same_words_as_the_one_of_the_tests
    words = ->(file) { File.read(file).scan(/^(\w+)\(([^)]*)\) ==/).to_h { |name, given| [name, given.split(",").size] } }

    assert_equal words.call("#{LIBRARY}/#{TLA::Tools::PINKYS}.tla"), words.call(STAND_IN)
    assert_equal({ "Blank" => 1, "Sum" => 1, "Count" => 1, "NotCompared" => 2, "NotFollowed" => 2 }, words.call(STAND_IN))
  end

  def test_the_built_gem_has_it
    root = File.expand_path("..", __dir__)
    gem = path("pinky-tla.gem")
    Dir.chdir(root) { capture_io { Gem::Package.build(Gem::Specification.load("pinky-tla.gemspec"), true, false, gem) } }

    assert_includes Gem::Package.new(gem).contents, STAND_IN.delete_prefix("#{root}/")
  end

  private

  def operators(expression) = [*(expression.value if expression.form == :operator), *expression.parts.flat_map { |part| operators(part) }]
end
