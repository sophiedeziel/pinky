# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/export"
require_relative "support/programs"

# Which fields a guard's block may read. A text that none reads is tried with one value, so a field that is missed here hides a mistake.
class ExportBlockTest < Minitest::Test
  include Programs

  class Account < Pinky::Aggregate
    field :handle, String
    field :digest, String
    field :salt, String
  end

  class SignIn < Pinky::Internal::Value
    field :given, String
    field :code, Integer
  end

  # Its reader of the handle isn't the one that Pinky made.
  class Odd < Pinky::Aggregate
    field :handle, String
    field :salt, String
    remove_method :handle

    def handle = salt
  end

  ALL = %i[handle digest salt].freeze
  # The body of a block that is given an account and an input, and what it may read of each. nil is a block that nobody can tell it of.
  READS = {
    # A method of the app is judged by what it is given.
    "Helper.same?(account.digest, input.given)" => [%i[digest], %i[given]],
    "Helper.right?(account, input.given)" => [ALL, %i[given]],
    "!Helper.right?(account, input.given) && input.code > 0" => [ALL, %i[given code]],
    "Helper.same?(account.to_h, input.given)" => [ALL, %i[given]],
    "Helper.same?([account], input.given)" => [ALL, %i[given]],
    "Helper.same?({ one: account }, input.given)" => [ALL, %i[given]],
    "Helper.same?(\"\#{account}\", input.given)" => [ALL, %i[given]],
    "Helper.same?(*account, input.given)" => [ALL, %i[given]],
    # A record that is used in any other way than by the name of a field.
    "one = account; one.digest == input.given" => nil,
    "one = account.digest; one == input.given" => [%i[digest], %i[given]],
    "account" => [ALL, []],
    "account.digest" => [%i[digest], []],
    "account.inspect == input.given" => [ALL, %i[given]],
    "account.send(:salt) == input.given" => nil,
    "account.instance_variable_get(:@salt) == input.given" => nil,
    "account.with(handle: input.given)" => [ALL, %i[given]],
    "account == input" => [ALL, %i[given code]],
    "account&.digest == input.given" => [%i[digest], %i[given]],
    # What is inside another block, a condition or a text.
    "[input.given].any? { |one| one == account.digest }" => [%i[digest], %i[given]],
    "[input.given].any? { |one| Helper.right?(account, one) }" => [ALL, %i[given]],
    "[1].any? { |one, two = account.salt| two }" => nil,
    "input.code > 1 ? account.digest.empty? : account.handle.empty?" => [%i[digest handle], %i[code]],
    "\"\#{account.handle}!\" == input.given" => [%i[handle], %i[given]],
    # Nobody can tell what these read.
    "same?(account.digest, input.given)" => nil,
    "self.same?(account.digest, input.given)" => nil,
    "@kept == input.given" => nil,
    "$kept == input.given" => nil,
    "binding.local_variable_get(:account).salt == input.given" => nil,
    "Kernel.binding.local_variable_get(:account)" => nil,
    "Kernel.send(:binding)" => nil,
    # Neither do these, which Block doesn't name anywhere.
    "Helper.instance_eval(\"1\")" => nil,
    "Helper.same?(account.digest, input.given) { 1 }" => nil,
    "Object.const_get(:Helper).same?(account.digest, input.given)" => nil,
    "account.method(:salt).call" => nil,
    "Proc.new { account }" => nil,
    "Helper.same?(yield, input.given)" => nil,
    "account.digest.then { it == input.given }" => nil,
    "begin; account.digest == input.given; rescue StandardError; false; end" => nil
  }.freeze

  def test_what_each_form_of_a_block_may_read
    READS.each do |body, reads|
      found = read("{ |account, input|\n  #{body}\n}")

      reads ? assert_equal(reads.map(&:sort), found&.map(&:sort), body) : assert_nil(found, body)
    end
  end

  def test_a_block_whose_place_or_parameters_say_too_little
    twin = "account.digest == input.given"

    assert_equal [%i[digest], %i[given]], read("{ |account, input| #{twin} }")
    assert_equal [%i[digest], %i[given]], read("do |account, input|\n  #{twin}\nend")
    assert_nil read("{ |account, input| #{twin} }; other = proc { |account| account }"), "two on one line"
    assert_nil read("{ |account, input| [input.given].any? { |one| one == account.digest } }"), "one inside the other, on one line"
    assert_nil read("{ |account, (input, more)| #{twin} }")
    assert_nil read("{ |account, input = account| #{twin} }")
    assert_nil read("{ |account, *input| true }")
    assert_nil read("{ _1.digest == _2.given }")
    # A method has no block to read, and neither has one that was made from a text with no file.
    assert_nil TLA::Export::Block.reads(Helper.method(:same?).to_proc, [Account, SignIn])
    assert_nil TLA::Export::Block.reads(eval("proc { |account, input| #{twin} }", binding, "nowhere.rb", 1), [Account, SignIn])
  end

  # The file changed since it was loaded, so the block of that line may be another one.
  def test_a_block_that_takes_other_values_than_the_one_in_the_file
    block = load("{ |account, input| account.digest == input.given }")
    write("guard.rb", "GUARD = proc { |one, two| one.digest == two.given }\n")

    assert_nil TLA::Export::Block.reads(block, [Account, SignIn])
  end

  def test_a_reader_of_the_app_may_read_anything
    assert_equal [%i[handle salt], []], TLA::Export::Block.reads(load("{ |account, input| account.handle.empty? }"), [Odd, SignIn])
    assert_equal [%i[salt], []], TLA::Export::Block.reads(load("{ |account, input| account.salt.empty? }"), [Odd, SignIn])
  end

  module Helper
    def self.same?(one, other) = one == other
    def self.right?(account, given) = "#{account.salt}#{given}" == account.digest
  end

  private

  def read(block) = TLA::Export::Block.reads(load(block), [Account, SignIn])

  def load(block)
    file = write("guard.rb", "GUARD = proc #{block}\n")
    eval("made = proc #{block}\nmade", binding, file, 1)
  end
end
