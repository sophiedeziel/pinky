# frozen_string_literal: true

require "pinky/internal/slice"
require "pinky/internal/proof"

module Pinky
  module Internal
    module TLA
      # The first spec of a part of an app, from its code: the behaviour of one aggregate and of what its flows touch, in
      # TLA+, and the values to try with TLC (RFC 0016, "Exporting a slice"). It runs none of the app's calls. The prover
      # follows its guards, rules, decide and evolve, and what it can't follow is a NotFollowed, listed at the top.
      #
      #   export = TLA::Export.of(Crossings::Sailing, Layout.modules, folder: Dir.pwd)
      #   export.name # => "Crossings"
      #   export.tla  # the text of Crossings.tla
      #   export.cfg  # the text of Crossings.cfg
      #
      # `gaps` are the NotFollowed, `remarks` what else makes the spec differ from the app, and `untried` what TLC would have
      # too much of to try. All of them are in the files too.
      #
      # It connects to no other spec: the parts of another module are written in this one (#186).
      Export = Data.define(:name, :tla, :cfg, :gaps, :remarks, :untried) do
        # @implements Export

        # `modules` has to be every module of the app. `folder` is the app's, for the places in its code, and `bounds` say how
        # many steps TLC plays, and with how many ids of each kind.
        def self.of(aggregate, modules, folder:, bounds: Search::BOUNDS, solver: {})
          slice = Slice.of(aggregate, modules)
          Proof::Ending.refused do
            export, file, changed = Proof.noting_changes do
              Prover::Solver.open(**solver) { |z3| Export::Writer.new(slice, modules, Export::Code.new(z3, folder), bounds).export }
            end
            next export unless file || changed

            # Part of it was followed without what changed, so it could say something else than the code does.
            why = Proof.disturbed(file)
            raise NoAnswer.new("There is no export of #{aggregate}: #{why.reason}.", "#{why.next_step}.")
          end
        end
      end
    end
  end
end

require_relative "export/following"
require_relative "export/formula"
require_relative "export/names"
require_relative "export/numbers"
require_relative "export/values"
require_relative "export/code"
require_relative "export/scope"
require_relative "export/records"
require_relative "export/operations"
require_relative "export/actions"
require_relative "export/config"
require_relative "export/writer"
