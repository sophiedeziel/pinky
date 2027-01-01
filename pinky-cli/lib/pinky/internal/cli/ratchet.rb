# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # `ratchet:` and `defining:` in `pinky.yml` (RFC 0016, "Loosening it" and "Defining and implementing are separate"):
      # what a person lets go backwards, with a reason, and who approves a defining change. `pnk check` and `pnk diff`
      # read them as plain values. `pnk diff BASE --ratchet` judges with them (Ratchet::Judged).
      module Ratchet
        # What `pinky.yml` says. `modules` holds what each module may lose, by the module's name.
        Written = Data.define(:modules, :approvers, :protected) do
          # @implements Written

          def self.none = new(modules: {}, approvers: [], protected: [])

          def of(name) = modules.fetch(name, Allowed.none)

          # The values that `lose:` drops from what a module's contract remembers, by the call and the input.
          def lost(name) = of(name).lose.to_h { |lose| [[lose.call, lose.input], lose.values] }
        end

        # What one module may lose. `search` is nil when it has no `search:`.
        Allowed = Data.define(:retire, :lower, :search, :lose) do
          # @implements Allowed

          def self.none = new(retire: [], lower: [], search: nil, lose: [])

          def entries = [*retire, *lower, search, *lose].compact
        end

        # A rule that may go (`to` is nil), or whose level may go down to `to`. `of` is what declares it, as the contract
        # names it. `line` is where it is in `pinky.yml`.
        Rule = Data.define(:sentence, :of, :to, :because, :line) do
          # @implements Rule

          def to_s = "#{to ? "lower:" : "retire:"} the rule #{sentence.inspect} of #{of}#{" to #{to}" if to}"
        end

        # How far the search may go down: each bound to its number, and `values` to field_limits.
        Bounds = Data.define(:bounds, :values, :because, :line) do
          # @implements Bounds

          def to_s = "search: #{[*bounds.map { |name, number| "#{name}: #{number}" }, *("values: #{values}" if values)].join(", ")}"
        end

        # Values that the search of a call may stop trying, or that the contract may stop remembering.
        Lose = Data.define(:call, :input, :values, :because, :line) do
          # @implements Lose

          def to_s = "tried_values: lose: #{values.join(", ")} for the input #{call}.#{input}"
        end
      end
    end
  end
end
