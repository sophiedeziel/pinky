# frozen_string_literal: true

require_relative "internal/layout"

module Pinky
  # Loads an app: every file under `folder`/app/, one kind at a time across all modules, so that no app keeps an order
  # by hand. Raises if a file isn't where the layout puts what it defines (RFC 0013).
  def self.load_app(folder)
    Internal::Layout.new(folder).load
    nil
  end
end
