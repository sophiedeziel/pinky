# frozen_string_literal: true

module Vouchers
  class VoucherGranted < Pinky::Event
    field :credits, Integer
  end

  class VoucherRedeemed < Pinky::Event
    field :seats, Integer
  end
end
