# frozen_string_literal: true

module Vouchers
  class Grant < Pinky::Operation
    creates Voucher
    emits VoucherGranted
    input { field :credits, Integer, min: 1, max: 10 }

    def decide(input) = [VoucherGranted.new(credits: input.credits)]
  end
end
