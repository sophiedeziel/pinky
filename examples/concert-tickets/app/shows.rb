# frozen_string_literal: true

# A venue sells the seats of its shows, at the door or with a voucher.
module Shows
  extend Pinky::BoundedContext
  exposes :announce, :sell, :buy_with_voucher, :close, :seats
end
