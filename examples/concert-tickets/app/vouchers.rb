# frozen_string_literal: true

# A venue gives vouchers, each worth some seats at any show.
module Vouchers
  extend Pinky::Module
  exposes :grant, :show_voucher
  exposes :redeem, to: :flows
end
