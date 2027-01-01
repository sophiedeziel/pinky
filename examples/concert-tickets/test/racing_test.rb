# frozen_string_literal: true

require "minitest/autorun"
require_relative "../app"

# Many buyers at once, for the last seats of one show. Each call is judged on the show as it is when the call runs, so the
# show never sells more seats than it has, and a refused buyer loses nothing.
class RacingTest < Minitest::Test
  BUYERS = 12

  def run = Pinky.from_empty { super }

  def test_buyers_at_the_door_never_get_more_seats_than_there_are
    show = Shows.announce(capacity: 5).value[:show_id]

    answers = all_at_once(BUYERS) { Shows.sell(show_id: show, seats: 1) }

    assert_equal 5, answers.count(&:ok?)
    assert_equal [:sold_out] * (BUYERS - 5), answers.reject(&:ok?).map { |answer| answer.refusal.code }
    assert_equal({ sold: 5, status: :on_sale, seats_left: 0 }, Shows.seats(show_id: show).value)
  end

  def test_a_buyer_refused_in_the_flow_keeps_the_voucher_credits
    show = Shows.announce(capacity: 3).value[:show_id]
    vouchers = Array.new(BUYERS) { Vouchers.grant(credits: 2).value[:voucher_id] }

    answers = all_at_once(BUYERS) { |buyer| Shows.buy_with_voucher(show_id: show, voucher_id: vouchers[buyer], seats: 1) }

    assert_equal 3, answers.count(&:ok?)
    assert_equal [:sold_out] * (BUYERS - 3), answers.reject(&:ok?).map { |answer| answer.refusal.code }
    credits = vouchers.map { |voucher| Vouchers.show_voucher(voucher_id: voucher).value[:credits] }
    assert_equal [1] * 3 + [2] * (BUYERS - 3), credits.sort
    assert_equal 3, Shows.seats(show_id: show).value[:sold]
  end

  def test_a_show_closed_during_the_rush_sells_nothing_after
    show = Shows.announce(capacity: 100).value[:show_id]

    answers = all_at_once(BUYERS) { |buyer| buyer.zero? ? Shows.close(show_id: show) : Shows.sell(show_id: show, seats: 1) }

    sold = answers.drop(1).count(&:ok?)
    assert_predicate answers.first, :ok?
    assert_equal [:not_on_sale] * (BUYERS - 1 - sold), answers.drop(1).reject(&:ok?).map { |answer| answer.refusal.code }
    assert_equal({ sold:, status: :closed, seats_left: 100 - sold }, Shows.seats(show_id: show).value)
  end

  private

  # Starts one thread per buyer, lets them all go at the same moment, and gives their answers in the buyers' order.
  def all_at_once(count)
    gate = Queue.new
    threads = Array.new(count) do |buyer|
      Thread.new do
        gate.pop
        yield buyer
      end
    end
    count.times { gate << :go }
    threads.map(&:value)
  end
end
