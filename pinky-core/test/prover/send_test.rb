# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require "pinky/internal/prover"
require_relative "../support/claims"

# Ruby's `send` and `__send__` reach every method of an object, its private and protected ones too. What stands for a value
# has methods of the prover's own among those, and Kernel's private ones see it as self. A value has none of the first, so
# a call to any of them must stop the walk, never answer for the value (#174).
class SendTest < Minitest::Test
  include Pinky::Internal::Prover
  include Claims

  # Each stand-in, what it makes of an unknown integer, and the type that it says it is.
  STAND_INS = {
    SymbolicInteger => [->(a) { a }, Integer],
    SymbolicText => [->(a) { SymbolicText.new(a, a) }, String],
    StrippedText => [->(a) { SymbolicText.new(a, a).strip }, String],
    SymbolicId => [->(a) { SymbolicId.new(a) }, Pinky::Id]
  }.freeze

  # The app's code reads the issue's helper through `send`, and goes another way when it raises, as it does in production.
  module Doubles
    def self.text(input, how, long)
      return "ok" if input.length < 10

      how.call(input)
      "ok"
    rescue NoMethodError
      "a" * long
    end
  end

  def test_send_stops_at_every_method_that_the_value_lacks
    STAND_INS.each do |own, (make, type)|
      names = (own.private_instance_methods + own.protected_instance_methods).select { |name| own.instance_method(name).owner.name.to_s.start_with?("Pinky::") }
      refute_empty names, own

      [*names, :eval, :binding, :no_such_method, "pinky_walk"].each do |name|
        %i[send __send__].each do |via|
          outcomes = Exploration.paths(:a) do |a|
            make.call(a).public_send(via, name, "@walk")
          rescue StandardError
            :raised
          end.map(&:outcome)

          assert_equal [NoTranslation], outcomes.map(&:class).uniq, "#{own} #{via}(#{name.inspect})"
          assert_match(/\A#{type}#send calls :#{Regexp.escape(name.to_s)}, which isn't a public method of #{type}/, outcomes.first.reason) unless name == :no_such_method
        end
      end
    end
  end

  def test_send_with_a_public_method_answers_as_the_call_by_its_name
    {
      SymbolicInteger => { ->(a) { a + 1 > 3 } => ->(a) { a.send(:+, 1) > 3 }, ->(a) { a < 3 } => ->(a) { a.__send__("<", 3) } },
      SymbolicText => { ->(t) { t.length < 3 } => ->(t) { t.send(:length) < 3 }, ->(t) { t == "ab" } => ->(t) { t.__send__("==", "ab") } },
      StrippedText => { ->(t) { t.empty? } => ->(t) { t.send(:empty?) } },
      SymbolicId => { ->(i) { i == i } => ->(i) { i.send(:==, i) } }
    }.each do |own, pairs|
      follow = ->(code) { Exploration.paths(:a) { |a| code.call(STAND_INS.fetch(own).first.call(a)) }.map { |path| [path.outcome.value, path.conditions.map(&:to_smt)] } }

      pairs.each { |direct, sent| assert_equal follow.call(direct), follow.call(sent), own }
    end
  end

  # A name that is itself unknown can't be followed.
  def test_send_stops_at_a_name_that_stands_for_a_text
    outcomes = Exploration.paths(:a, :b) { |a, b| SymbolicText.new(a, a).send(SymbolicText.new(b, b)) }.map(&:outcome)

    assert_equal [NoTranslation], outcomes.map(&:class).uniq
  end

  # The issue's case: in production the helper raises, so the text is 60 characters, which breaks the rule. The twin is the
  # same code that never breaks it. Neither reads proved, since the walk can't follow the call. A public method through
  # `send` still proves.
  def test_a_rule_that_send_breaks_is_never_proved
    calls = {
      send: ->(input) { input.send(:itself?, "x") },
      __send__: ->(input) { input.__send__(:itself?, "x") },
      eval: ->(input) { raise NoMethodError if input.send(:eval, "@length").nil? }
    }
    calls.each do |name, how|
      assert_equal 60, Doubles.text(("x" * 12).freeze, how, 60).length, name

      [60, 40].each { |long| refute_proved claim(app(how, long), "the text is short"), "String#send calls" }
    end

    assert_predicate claim(app(->(input) { input.send(:length) }, 40), "the text is short"), :proved?
  end

  private

  def app(how, long)
    Module.new do
      extend Pinky::BoundedContext

      exposes :write
      written = const_set(:Written, Class.new(Pinky::Event) { field :text, String })
      note = const_set(:Note, Class.new(Pinky::Aggregate) do
        field :text, String
        invariant("the text is short") { |note| note.text.length <= 48 }
        evolve { creates(written) { |event| new(text: event.text) } }
      end)
      const_set(:Write, Class.new(Pinky::Operation) do
        creates note
        emits written
        input { field :text, String }
        define_method(:decide) { |input| [written.new(text: SendTest::Doubles.text(input.text, how, long))] }
      end)
    end
  end
end
