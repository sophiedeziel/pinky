# frozen_string_literal: true

module Vouchers
  class Voucher < Pinky::Aggregate
    field :credits, Integer

    invariant("a voucher never has fewer than zero credits", refusal: :not_enough_credits) { |voucher| voucher.credits >= 0 }

    evolve do
      creates(VoucherGranted) { |event| new(credits: event.credits) }
      on(VoucherRedeemed) { |voucher, event| voucher.with(credits: voucher.credits - event.seats) }
    end
  end
end
