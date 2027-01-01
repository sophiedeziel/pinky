# frozen_string_literal: true

module Vouchers
  # Only a flow runs it, so that a voucher always buys a seat.
  class Redeem < Pinky::Operation
    changes Voucher
    emits VoucherRedeemed
    input { field :seats, Integer, min: 1, max: 4 }

    requires("the voucher has a credit for each seat", refusal: :not_enough_credits, next: "Pay for the other seats.") do |voucher, input|
      input.seats <= voucher.credits
    end

    def decide(_voucher, input) = [VoucherRedeemed.new(seats: input.seats)]
  end
end
