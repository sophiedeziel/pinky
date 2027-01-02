# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# Which values TLC tries of an input, and which are named since they aren't tried (RFC 0016, "The values to try", #178). In a
# file of its own, so that it runs beside ExportValuesTest: each spec that is checked starts Java three times.
class ExportTriedTest < Minitest::Test
  include Exported

  # A guard whose number is on no field, and enough texts to choose from that some values are taken out (#246, found by tickoff).
  FILES = <<~'RUBY'
    module Files
      extend Pinky::BoundedContext
      class Attached < Pinky::Event
        field :name, String
        field :size, Integer
        field :type, String
      end
      class File < Pinky::Aggregate
        field :name, String
        field :size, Integer
        field :type, String
        evolve { creates(Attached) { |event| new(name: event.name, size: event.size, type: event.type) } }
      end
      class Attach < Pinky::Operation
        TYPES = %w[pdf png jpeg gif webp plain].freeze
        creates File
        emits Attached
        input { field :name, String; field :size, Integer, min: 1; field :type, String }
        requires("it has a name", refusal: :no_name) { |input| !input.name.empty? }
        requires("it is at most 10 MB", refusal: :too_big) { |input| input.size <= 10_485_760 }
        requires("its type is known", refusal: :unknown_type) { |input| TYPES.include?(input.type) }
        def decide(input) = [Attached.new(name: input.name, size: input.size, type: input.type)]
      end
      exposes :attach
    end
  RUBY

  # `extra` are inputs of two values and more, which nothing asks about.
  def files(extra, changes = {})
    fields = (1..extra).map { |at| "field :n#{at}, Integer, min: 1, max: 9; " }.join
    changes = { "input { field :name" => "input { #{fields}field :name" }.merge(changes) if extra.positive?
    export("Files::File", FILES, changes)
  end

  def test_each_guard_keeps_a_value_that_it_refuses_before_spare_ones_that_it_accepts
    some = files(5)

    assert_operator some.untried.size, :>, 0
    assert_includes tried(some, "Attach_name"), '""'
    assert_includes tried(some, "Attach_size"), 10_485_761
    assert_operator tried(some, "Attach_type") - TYPES, :!=, []
    refute_match(/refuses none/, some.cfg)
    # With what each guard refuses in the values, one that is dead shows: this one never refuses.
    never = 'Too_big_refuses == file = file /\\ \\A size \\in Attach_size : size <= 10485760'
    assert_equal :invariant, broken(real_java, some, more: never, rules: ["Too_big_refuses"], steps: 1)
    assert_checked some
  end
  TYPES = %w["pdf" "png" "jpeg" "gif" "webp" "plain"].freeze

  def test_every_value_that_a_guard_compares_with_and_is_not_tried_is_named
    [0, 5, 14].each do |extra|
      found = files(extra)
      named = found.untried.grep(/^  Attach_(?:name|size|type): /).join("\n")
      { "name" => ['""'], "size" => %w[10485760 10485761], "type" => TYPES }.each do |field, asked|
        asked.each do |value|
          tries = tried(found, "Attach_#{field}").map(&:to_s)
          said = named.match?(/^  Attach_#{field}: .*(?<![\w"])#{Regexp.escape(value)}(?![\w"])/)
          assert_equal !tries.include?(value), said, "#{value} of #{field}, with #{extra} more inputs"
        end
      end
      # Nothing asks about this one.
      refute_match(/10485759/, named)
      found.untried.each { |line| assert_includes found.cfg, "\\* #{line}\n" }
      assert_checked found
    end
  end

  # Thirteen guards of an input each: a second value for all of them would be too many calls.
  def test_a_guard_that_refuses_none_of_the_values_is_named
    guards = (1..13).map { |at| "requires(\"n#{at} is small\", refusal: :large) { |input| input.n#{at} <= 5 }" }.join("; ")
    many = files(13, { 'requires("it has a name"' => "#{guards}; requires(\"it has a name\"" })
    lines = many.untried.drop_while { |line| line != "These guards refuse none of the values that are tried:" }.drop(1)
    dead = (1..13).select { |at| tried(many, "Attach_n#{at}").all? { |value| value <= 5 } }

    refute_empty dead
    assert_equal dead.map { |at| "  Attach_n#{at}: Files::Attach: \"n#{at} is small\"" }, lines.grep(/n\d+ is small/)
    # One that the input's own limit makes dead, and one whose number no value was chosen for.
    other = files(1, { 'requires("it has a name"' => 'requires("dead", refusal: :no) { |input| input.n1 <= 20 }; requires("twice", refusal: :no) { |input| input.size * 2 <= 1_000_000 }; requires("it has a name"', "10_485_760" => "3" })
    assert_equal ['  Attach_n1: Files::Attach: "dead"', '  Attach_size: Files::Attach: "twice"'], other.untried.last(2)
    assert_checked many, other
  end

  # An order costs its units and 500 for shipping, and only the amount that it owes pays for it (#246, found by storefront).
  ORDERS = <<~'RUBY'
    module Orders
      extend Pinky::BoundedContext
      class Opened < Pinky::Event
        field :units, Integer
        field :total, Integer
      end
      class Paid < Pinky::Event
      end
      class Order < Pinky::Aggregate
        field :units, Integer
        field :total, Integer
        machine :status, refusal: :not_open do
          on Opened, to: :open
          on Paid, from: :open, to: :paid
        end
        evolve do
          creates(Opened) { |event| new(units: event.units, total: event.total) }
          on Paid
        end
      end
      class Open < Pinky::Operation
        creates Order
        emits Opened
        input { field :units, Integer, min: 3, max: 10 }
        def decide(input) = [Opened.new(units: input.units, total: input.units < 6 ? (input.units * 100) + 500 : input.units * 90)]
      end
      class Pay < Pinky::Operation
        changes Order
        emits Paid
        input { field :amount, Integer, min: 1 }
        requires("it is what the order costs", refusal: :wrong_amount) { |order, input| input.amount == order.total }
        def decide(_, _) = [Paid.new]
      end
      exposes :open, :pay
    end
  RUBY

  def test_an_amount_pays_for_an_order_that_the_values_can_open
    never_paid = 'Never_paid == \\A id \\in DOMAIN order : order[id].status # "paid"'
    found = export("Orders::Order", ORDERS)

    turned = export("Orders::Order", ORDERS, { "input.units < 6 ? (input.units * 100) + 500 : input.units * 90" => "input.units > 5 ? input.units * 90 : (input.units * 100) + 500" })
    [found, turned].each do |one|
      paying = tried(one, "Open_units").select { |units| units.between?(3, 5) }.map { |units| (units * 100) + 500 }
      refute_empty tried(one, "Pay_amount") & paying
      # The guard doesn't ask about the units.
      assert_empty tried(one, "Pay_amount") & (3..10).to_a
    end
    assert_equal :invariant, broken(real_java, found, more: never_paid, rules: ["Never_paid"], steps: 3)
    # Without that amount, no order is ever paid, and nothing shows it.
    assert_nil broken(real_java, found, more: never_paid, rules: ["Never_paid"], steps: 3, values: { "Pay_amount" => "{1, 2}" })
    # An amount that wasn't followed is no example.
    lost = export("Orders::Order", ORDERS, { "(input.units * 100) + 500" => "input.units.digits.sum" })
    assert_empty tried(lost, "Pay_amount").select { |amount| amount > 100 }
    assert_checked turned, lost
  end

  # A call gets the first refusal only, so a value that both refuse says nothing of the second guard.
  def test_a_guard_keeps_a_value_that_no_other_guard_refuses
    two = 'requires("under ten", refusal: :ten) { |input| input.size < 10 }; requires("under five", refusal: :five) { |input| input.size < 5 }'
    found = files(5, { 'requires("it is at most 10 MB", refusal: :too_big) { |input| input.size <= 10_485_760 }' => two })
    sizes = tried(found, "Attach_size")

    assert_includes sizes, 10
    refute_empty sizes & (5..9).to_a
    assert_checked found
  end

  # The spec has a NotFollowed there, which lets every value through.
  def test_a_guard_that_was_not_followed_past_its_limit_refuses_nothing
    half = files(0, { "input.size <= 10_485_760" => "input.size <= 10_485_760 || input.size.digits.any?" })

    assert_equal ['  Attach_size: Files::Attach: "it is at most 10 MB"'], half.untried.last(1)
    assert_checked half
  end

  # Below ten, the answer changes between nine and ten, and not between ten and eleven.
  def test_the_two_values_between_which_the_answer_changes_are_named
    under = files(14, { "input.size <= 10_485_760" => "input.size < 10" })
    named = under.untried.grep(/^  Attach_size: /).join

    [9, 10].each { |size| assert_equal !tried(under, "Attach_size").include?(size), named.match?(/\b#{size}\b/), named }
    assert_match(/\b9\b/, named)
    refute_match(/\b11\b/, named)
    assert_checked under
  end

  # The effect asks, and no guard about the name alone, so none keeps one of them. The first guard only lets the name have a character.
  def test_a_blank_text_that_is_not_tried_is_named
    asked = "size: input.name.strip.match?(/\\A[[:space:]]*\\z/) ? 1 : input.size"
    blank = files(14, { "!input.name.empty?" => "input.name.length >= input.n1", "size: input.size" => asked })

    refute_includes tried(blank, "Attach_name"), '""'
    assert_includes blank.untried, '  Attach_name: "", " "'
    assert_checked blank
  end

  # 280 is written small only where it is the length of a text.
  def test_a_number_that_is_a_length_too_is_tried_as_it_is
    both = files(0, { "!input.name.empty?" => "input.name.length <= 280", "10_485_760" => "280" })

    assert_empty [280, 281] - tried(both, "Attach_size")
    assert_includes both.cfg, "Limit_280 = 3"
    assert_checked both
  end

  # The .cfg has a small number in the place of 280, and the real one is named.
  def test_a_length_that_is_not_tried_is_named_by_its_real_number
    long = files(14, { "!input.name.empty?" => "input.name.length <= 280" })

    assert_includes tried(long, "Attach_name"), '"aaaa"'
    assert_match(/^  Attach_name: a text of 280 characters$/, long.untried.join("\n"))
    assert_checked long, files(0, { "!input.name.empty?" => "input.name.length <= 280" })
  end
end
