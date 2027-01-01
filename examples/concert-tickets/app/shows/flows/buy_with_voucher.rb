# frozen_string_literal: true

module Shows
  # The voucher pays and the show sells, or neither happens.
  class BuyWithVoucher < Pinky::Flow
    part Vouchers::Redeem
    part Sell

    ensures("each seat sold uses one credit") do |before, after, _input|
      before.voucher.credits - after.voucher.credits == after.show.sold - before.show.sold
    end
  end
end
