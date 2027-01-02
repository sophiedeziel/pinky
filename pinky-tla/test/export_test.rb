# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/exported"

# The first spec of an aggregate, from the app's code (RFC 0016, "Exporting a slice", #178). Each mistake has its correct twin.
class ExportTest < Minitest::Test
  include Exported

  SHOP = <<~'RUBY'
    module Quotes
      extend Pinky::BoundedContext
      class Quoted < Pinky::Event
        field :rate, Integer
      end
      class Quote < Pinky::Aggregate
        field :rate, Integer, min: 1, max: 20
        evolve { creates(Quoted) { |event| new(rate: event.rate) } }
        def rate_now = rate
      end
      class Open < Pinky::Operation
        creates Quote
        emits Quoted
        input { field :rate, Integer, min: 1, max: 20 }
        def decide(input) = [Quoted.new(rate: input.rate)]
      end
      class Lookup < Pinky::Operation
        reads Quote
        answers rate_now: Integer
      end
      class Placed < Pinky::Event
        field :units, Integer
        field :rate, Integer
      end
      class Order < Pinky::Aggregate
        field :units, Integer, min: 0
        field :rate, Integer, min: 0
        evolve { creates(Placed) { |event| new(units: event.units, rate: event.rate) } }
      end
      class Place < Pinky::Operation
        creates Order
        emits Placed
        input do
          field :units, Integer, min: 1, max: 10
          field :rate, Integer, min: 1, max: 20
        end
        ensures("the order is for the units asked") { |after, input| after.units == input.units }
        def decide(input) = [Placed.new(units: input.units, rate: input.rate)]
      end
      class Checkout < Pinky::Flow
        part Lookup, rate_now: :rate
        part Place
        ensures("the order has the rate of its quote") { |_, after, _| after.order.rate == after.quote.rate }
      end
      exposes :open, :checkout
    end
  RUBY

  # As `pnk spec` will ask of each part, once it is allowed (RFC 0016, "A call and a step", #180).
  PLACED = <<~'TLA'
    Placed_right == \A order_id \in OrderIds \ DOMAIN order, units \in Checkout_units, quote_id \in DOMAIN quote :
      LET rate == Lookup_rate_now(quote, quote_id)
      IN (units \in 1..10 /\ Place_allowed(order, order_id, units, rate)) =>
           Place_ensures(order, Place_after(order, order_id, units, rate), order_id, units, rate)
    Rate_kept == \A order_id \in DOMAIN order : \E quote_id \in DOMAIN quote : order[order_id].rate = quote[quote_id].rate
  TLA

  # #151: a read's answer decides what a later part stores.
  def test_a_read_that_answers_seven_and_then_eight
    right = export("Quotes::Order", SHOP)

    assert_equal "Lookup_rate_now(before, quote_id) == before[quote_id].rate", definition(right, "Lookup_rate_now")
    assert_match(/rate == Lookup_rate_now\(quote, quote_id\)/, definition(right, "Checkout"))
    assert_match(/Place_after\(order, order_id, units, rate\)/, definition(right, "Checkout"))
    assert_nil broken(real_java, right, more: PLACED, rules: %w[Placed_right Rate_kept], steps: 3)
  end

  def test_a_read_that_answers_one_more_is_exported_as_it_is
    wrong = export("Quotes::Order", SHOP, { "rate_now = rate" => "rate_now = rate + 1" })

    assert_equal "Lookup_rate_now(before, quote_id) == before[quote_id].rate + 1", definition(wrong, "Lookup_rate_now")
    assert_equal :invariant, broken(real_java, wrong, more: PLACED, rules: %w[Rate_kept], steps: 3)
    assert_nil broken(real_java, wrong, more: PLACED, rules: %w[Placed_right], steps: 3)
  end

  # #152: the action says faithfully what the code does, and only the postcondition shows that it is wrong.
  def test_a_postcondition_broken_by_one
    wrong = export("Quotes::Order", SHOP, { "units: input.units, rate" => "units: input.units + 1, rate" })

    assert_match(/units \|-> units \+ 1/, definition(wrong, "Place_after"))
    assert_match(%r{\A.*==\n  /\\ after\[order_id\]\.units = units\z}m, definition(wrong, "Place_ensures"))
    refute_match(/_ensures/, definition(wrong, "Checkout"))
    assert_equal :invariant, broken(real_java, wrong, more: PLACED, rules: %w[Placed_right], steps: 3)
    # The step that it is about still happens.
    assert_equal :invariant, broken(real_java, wrong, more: "None == order = <<>>", rules: %w[None], steps: 3)
  end

  BLOCKS = <<~'RUBY'
    module Accounts
      extend Pinky::BoundedContext
      class Opened < Pinky::Event
        field :rank, Integer
      end
      class Account < Pinky::Aggregate
        field :rank, Integer, min: 0, max: 9
        evolve { creates(Opened) { |event| new(rank: event.rank) } }
      end
      class Open < Pinky::Operation
        creates Account
        emits Opened
        input { field :rank, Integer, min: 0, max: 9 }
        def decide(input) = [Opened.new(rank: input.rank)]
      end
      class Check < Pinky::Operation
        reads Account
        answers :rank
      end
      class Blocked < Pinky::Event
        field :blocker_rank, Integer
        field :blockee_rank, Integer
      end
      class Block < Pinky::Aggregate
        field :blocker_rank, Integer
        field :blockee_rank, Integer
        evolve { creates(Blocked) { |event| new(blocker_rank: event.blocker_rank, blockee_rank: event.blockee_rank) } }
      end
      class Add < Pinky::Operation
        creates Block
        emits Blocked
        input do
          field :blocker_rank, Integer
          field :blockee_rank, Integer
        end
        requires("the blocker ranks higher", refusal: :too_low) { |input| input.blocker_rank > input.blockee_rank }
        def decide(input) = [Blocked.new(blocker_rank: input.blocker_rank, blockee_rank: input.blockee_rank)]
      end
      class BlockAccount < Pinky::Flow
        part Check, account_id: :blocker_id, rank: :blocker_rank
        part Check, account_id: :blockee_id, rank: :blockee_rank
        part Add
      end
      exposes :open, :block_account
    end
  RUBY

  def test_a_flow_that_uses_one_operation_twice_has_a_name_for_each_answer
    right = export("Accounts::Block", BLOCKS)
    found = definition(right, "BlockAccount")

    assert_match(/blocker_rank == Check_rank\(account, blocker_id\)$/, found)
    assert_match(/blockee_rank == Check_rank\(account, blockee_id\)$/, found)
    assert_match(/Add_allowed\(block, block_id, blocker_rank, blockee_rank\)/, found)
    higher = 'Higher == \A id \in DOMAIN block : block[id].blocker_rank > block[id].blockee_rank'
    assert_nil broken(real_java, right, more: higher, rules: %w[Higher], steps: 4)
  end

  def test_its_mix_up_is_found
    wrong = export("Accounts::Block", BLOCKS, { "blocker_rank: input.blocker_rank, blockee_rank: input.blockee_rank" => "blocker_rank: input.blockee_rank, blockee_rank: input.blocker_rank" })
    higher = 'Higher == \A id \in DOMAIN block : block[id].blocker_rank > block[id].blockee_rank'

    assert_equal :invariant, broken(real_java, wrong, more: higher, rules: %w[Higher], steps: 4)
  end

  # A bookmark is on a post or on a page, and a reply is stored before its post is looked for.
  POSTS = <<~'RUBY'
    module Posts
      extend Pinky::BoundedContext
      class Written < Pinky::Event
      end
      class Removed < Pinky::Event
      end
      class Post < Pinky::Aggregate
        machine :status, refusal: :gone do
          on Written, to: :live
          on Removed, from: :live, to: :removed
        end
        evolve do
          creates(Written) { |_| new }
          on Removed
        end
      end
      class Write < Pinky::Operation
        creates Post
        emits Written
        def decide(_) = [Written.new]
      end
      class CheckPost < Pinky::Operation
        reads Post
        answers :status
      end
      class Paged < Pinky::Event
      end
      class Page < Pinky::Aggregate
        field :size, Integer
        evolve { creates(Paged) { |_| new(size: 1) } }
      end
      class MakePage < Pinky::Operation
        creates Page
        emits Paged
        def decide(_) = [Paged.new]
      end
      class CheckPage < Pinky::Operation
        reads Page
        answers :size
      end
      class Noted < Pinky::Event
        field :target_id, Pinky::Id
      end
      class Note < Pinky::Aggregate
        field :target_id, Pinky::Id
        evolve { creates(Noted) { |event| new(target_id: event.target_id) } }
      end
      class Add < Pinky::Operation
        creates Note
        emits Noted
        answers :target_id
        input { field :target_id, Pinky::Id }
        def decide(input) = [Noted.new(target_id: input.target_id)]
      end
      class NoteOnPost < Pinky::Flow
        part Add
        part CheckPost, post_id: :target_id
      end
      class NoteOnPage < Pinky::Flow
        part Add
        part CheckPage, page_id: :target_id
      end
      exposes :write, :make_page, :note_on_post, :note_on_page
    end
  RUBY

  def posts(...) = export("Posts::Note", POSTS, ...)

  NAMED = 'Named == \A id \in DOMAIN note : note[id].target_id \in DOMAIN post \cup DOMAIN page'

  def test_a_field_that_holds_ids_of_two_aggregates_stored_before_they_are_checked
    right = posts

    assert_equal "Note == [target_id: AnyId]", definition(right, "Note")
    assert_match(/AnyId == NoteIds \\cup NoteIds_elsewhere \\cup .*PageIds.*PostIds.* \\cup OtherKinds$/, right.tla)
    assert_match(%r{\ACheckPost_allowed\(before, post_id\) ==\n  /\\ invalid_input:: post_id \\in PostIds \\cup PostIds_elsewhere\n  /\\ not_found:: post_id \\in DOMAIN before\z},
                 definition(right, "CheckPost_allowed"))
    # A caller may name one of any kind, and never one that isn't made yet.
    assert_match(/target_id \\in AnyId_given :\s+NoteOnPost\(/, definition(right, "Operations"))
    assert_match(/^AnyId_given == NoteIds_given \\cup PageIds_given \\cup PostIds_given \\cup OtherKinds$/, right.tla)
    # What the first part stored is within the fields, whatever the id: the check on calls would report it otherwise.
    stored = 'Stored == \A id \in NoteIds \ DOMAIN note, target_id \in AnyId_given : Add_after(note, id, target_id)[id] \in Note'
    assert_nil broken(real_java, right, more: "#{NAMED}\n#{stored}", rules: %w[Named Stored], steps: 4)
  end

  def test_a_flow_that_forgets_to_check_what_it_stored_is_found
    wrong = posts({ "  part Add\n    part CheckPost, post_id: :target_id\n" => "  part Add\n" })

    # It no longer reaches the posts, so the spec doesn't have them.
    refute_match(/^VARIABLES.*post/, wrong.tla)
    assert_equal :invariant, broken(real_java, wrong, more: NAMED.sub("DOMAIN post \\cup ", ""), rules: %w[Named], steps: 4)
  end

  # Another spec that uses this one gives the ids of its own aggregates as OtherKinds. Written by hand here: #186 will write it.
  PAYMENTS = <<~'RUBY'
    module Payments
      extend Pinky::BoundedContext
      class Held < Pinky::Event
        field :for_id, Pinky::Id
      end
      class Payment < Pinky::Aggregate
        field :for_id, Pinky::Id
        evolve { creates(Held) { |event| new(for_id: event.for_id) } }
      end
      class Hold < Pinky::Operation
        creates Payment
        emits Held
        input { field :for_id, Pinky::Id }
        def decide(input) = [Held.new(for_id: input.for_id)]
      end
      exposes :hold
    end
  RUBY

  def shop(java, other_kinds)
    payments = export("Payments::Payment", PAYMENTS)
    assert_checked payments
    write("spec/Payments.tla", payments.tla)
    spec = write("spec/Shop.tla", <<~TLA)
      ---- MODULE Shop ----
      EXTENDS Integers, TLC
      CONSTANTS OrderIds, SubscriptionIds, PaymentIds, PaymentIds_elsewhere
      VARIABLES order, subscription, payment
      Payments == INSTANCE Payments WITH OtherKinds <- #{other_kinds}
      Init == order = {} /\\ subscription = {} /\\ payment = <<>>
      Open == \\/ \\E id \\in OrderIds : order' = order \\cup {id} /\\ UNCHANGED <<subscription, payment>>
              \\/ \\E id \\in SubscriptionIds : subscription' = subscription \\cup {id} /\\ UNCHANGED <<order, payment>>
      Pay == \\E payment_id \\in PaymentIds \\ DOMAIN payment, for_id \\in order \\cup subscription :
               Payments!Hold(payment_id, for_id) /\\ UNCHANGED <<order, subscription>>
      Next == Open \\/ Pay
      Fields == Payments!Fields
      ====
    TLA
    config = write("spec/Shop.cfg", <<~CFG)
      INIT Init
      NEXT Next
      INVARIANT Fields
      CHECK_DEADLOCK FALSE
      CONSTANTS
        OrderIds = {o}
        SubscriptionIds = {s}
        PaymentIds = {p, q}
        PaymentIds_elsewhere = {e}
    CFG
    TLA::TLC.new(java).check(spec, config:, timeout: 120).broken
  end

  def test_another_spec_gives_the_ids_of_both_its_aggregates
    java = real_java

    assert_nil shop(java, "OrderIds \\cup SubscriptionIds")
  end

  def test_with_the_ids_of_one_only_a_correct_app_fails
    java = real_java

    assert_equal :invariant, shop(java, "OrderIds")
  end
end
