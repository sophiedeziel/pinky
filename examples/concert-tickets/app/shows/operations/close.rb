# frozen_string_literal: true

module Shows
  class Close < Pinky::Operation
    changes Show
    emits SalesClosed

    def decide(_show, _input) = [SalesClosed.new]
  end
end
