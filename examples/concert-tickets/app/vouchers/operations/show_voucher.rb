# frozen_string_literal: true

module Vouchers
  class ShowVoucher < Pinky::Operation
    reads Voucher
    answers :credits
  end
end
