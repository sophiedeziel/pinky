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
      # It connects to the specs that are there of the modules whose records it has (RFC 0016, "Flows"), and only then needs Java. Where
      # Pinky can't work that out yet, it writes no file (#186, RFC 0036). `uses` are the files of those that it connects to.
      Export = Data.define(:name, :tla, :cfg, :gaps, :remarks, :untried, :notes, :uses) do
        # @implements Export

        # `modules` has to be every module of the app. `folder` is the app's, for the places in its code, and `bounds` say how
        # many steps TLC plays, and with how many ids of each kind. `specs` are the folders to look for other specs in, the first one first.
        def self.of(aggregate, modules, folder:, bounds: Search::BOUNDS, solver: {}, specs: [])
          slice = Slice.of(aggregate, modules)
          others = Export::Others.new(slice, modules)
          beside = Export::Beside.new(specs, app: folder)
          there = others.names.select { |name| beside.file(Export::Others.written(name)) }
          obstacle = others.obstacle(modules.map { |mod| mod.name.to_s }.select { |name| beside.file(Export::Others.written(name)) }) if there.any?
          if obstacle
            raise NoAnswer.new("#{Export::Others.home(aggregate)} can't be connected to #{there.map { |name| beside.file(Export::Others.written(name)) }.join(", ")}: " \
                               "#{obstacle}. Pinky can't work that out yet (#186), so it wrote no file.",
                               "give that flow a part of its own module, or move it into a module that it has a part of. Then run this again.")
          end

          notes = Export.notes(others, there, beside)
          write = lambda do |used, read, more = []|
            Export.followed(aggregate) do
              Prover::Solver.open(**solver) { |z3| Export::Writer.new(used.any? ? others.connected(there) : slice, modules, Export::Code.new(z3, folder), bounds, used, more + notes, read).export }
            end
          end
          return write.call([], nil) if there.empty?

          Export::Connecting.new(Export::Others.home(aggregate), modules, there, beside).export(&write)
        end

        # What the block writes, unless the app's code changed meanwhile: it could say something else than the code does.
        def self.followed(aggregate)
          Proof::Ending.refused do
            export, file, changed = Proof.noting_changes { yield }
            next export unless file || changed

            why = Proof.disturbed(file)
            raise NoAnswer.new("There is no export of #{aggregate}: #{why.reason}.", "#{why.next_step}.")
          end
        end

        # What a person has to know of the other modules' specs, beside what is in this one.
        def self.notes(others, there, beside)
          notes = others.nowhere.map { |flow| "#{flow} touches nothing of its own module, so no spec has it whole, and its own rules are checked in none." }
          notes + others.names.filter_map do |name|
            file = beside.misnamed(Export::Others.written(name)) unless there.include?(name)
            "#{file} isn't used: the spec of #{name} has to be called #{Export::Others.written(name)}.tla, in that case." if file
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
require_relative "export/others"
require_relative "export/beside"
require_relative "export/settings"
require_relative "export/used"
require_relative "export/connecting"
require_relative "export/writer"
require_relative "export/block"
require_relative "export/texts"
require_relative "export/halves"
