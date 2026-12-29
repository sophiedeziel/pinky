# frozen_string_literal: true

require "minitest/autorun"
require "pinky"
require_relative "support/misdeclared"

class ValueTest < Minitest::Test
  include Misdeclared

  class Sailing < Pinky::Internal::Value
    field :name, String
    field :capacity, Integer, min: 1, max: 400
    field :aboard, Integer
  end

  def sailing(**changes) = Sailing.new(name: "Morning", capacity: 40, aboard: 0, **changes)

  def test_a_value_reads_its_fields
    assert_equal ["Morning", 40, 0], [sailing.name, sailing.capacity, sailing.aboard]
  end

  def test_a_value_is_immutable
    assert_predicate sailing, :frozen?
    assert_predicate sailing.name, :frozen?
    refute_respond_to sailing, :aboard=
  end

  def test_a_value_does_not_share_the_string_it_was_given
    name = +"Morning"
    value = sailing(name:)
    name << " ferry"

    assert_equal "Morning", value.name
  end

  def test_values_compare_by_value
    assert_equal sailing, sailing
    assert_equal sailing.hash, sailing.hash
    assert sailing.eql?(sailing)
    refute_equal sailing, sailing(aboard: 1)
  end

  def test_values_of_two_classes_are_never_equal
    other = Class.new(Pinky::Internal::Value) do
      field :name, String
      field :capacity, Integer, min: 1, max: 400
      field :aboard, Integer
    end

    refute_equal sailing, other.new(name: "Morning", capacity: 40, aboard: 0)
  end

  def test_with_makes_a_changed_copy
    boarded = sailing.with(aboard: 3)

    assert_equal 3, boarded.aboard
    assert_equal 0, sailing.aboard
    assert_equal sailing(aboard: 3), boarded
  end

  def test_with_keeps_the_limits
    error = assert_raises(Pinky::Violation) { sailing.with(capacity: 0) }
    assert_match(/capacity/, error.message)
  end

  def test_every_field_is_required
    assert_raises(Pinky::Violation) { Sailing.new(name: "Morning", capacity: 40) }

  end

  def test_the_fields_are_plain_data_in_declared_order
    fields = Sailing.fields

    assert_equal %i[name capacity aboard], fields.map(&:name)
    assert_equal [String, Integer, Integer], fields.map(&:type)
    assert_equal [nil, 1, nil], fields.map(&:min)
    assert_equal [nil, 400, nil], fields.map(&:max)
    assert fields.all?(&:frozen?)
  end

  # The list is kept between two askings (#117), and never outlives a declaration: here, above or by adoption.
  def test_a_field_declared_later_is_in_the_fields
    above = Class.new(Pinky::Internal::Value) { field :a, Integer }
    below = Class.new(above) { field :b, Integer }
    input = Pinky::Internal::Input.for(Sailing)

    assert_equal [%i[a], %i[a b], []], [above, below, input].map { |kind| kind.fields.map(&:name) }
    assert_same below.fields, below.fields
    assert_predicate below.fields, :frozen?

    above.field :c, Integer
    below.field :d, Integer
    input.adopt(Sailing.fields.first)

    assert_equal [%i[a c], %i[a c b d], %i[name]], [above, below, input].map { |kind| kind.fields.map(&:name) }
    assert_equal({ a: 1, c: 2, b: 3, d: 4 }, below.new(a: 1, b: 3, c: 2, d: 4).to_h)
    assert_raises(Pinky::Violation) { below.new(a: 1, b: 3) }
  end

  def test_a_field_is_declared_once
    assert_misdeclared { Class.new(Pinky::Internal::Value) { field :x, Integer; field :x, String } }
  end

  def test_a_field_does_not_hide_a_method_every_value_has
    %i[with to_h hash].each do |name|
      assert_misdeclared { Class.new(Pinky::Internal::Value) { field name, Integer } }
    end
  end

  # Otherwise a subclass could answer something else than what was checked.
  def test_a_text_is_kept_as_a_plain_string
    loud = Class.new(String) { def empty? = true }
    kept = Class.new(Pinky::Event) { field :text, String }.new(text: loud.new("hello")).text

    assert_equal [String, "hello", false], [kept.class, kept, kept.empty?]

    odd = +"hello"
    def odd.empty? = true
    refute_empty Class.new(Pinky::Event) { field :text, String }.new(text: odd.freeze).text
  end

  class Titled < Pinky::Internal::Value
    field :title, String
  end

  # Ruby notes on a text that it is broken, and keeps the note after the broken part is cut. `strip` raises for it.
  def test_a_text_is_kept_without_what_ruby_noted_on_it
    cut = +"Zo\xC3\xA9\xEF"
    refute_predicate cut, :valid_encoding?
    cut.slice!(-1)
    twin = -cut # Ruby may give this one for any equal text.

    [cut, twin, +"Zoé"].each { |title| assert_equal "Zoé", Titled.new(title:).title.strip }
    assert_predicate Titled.new(title: cut).title, :frozen?
  end
end
