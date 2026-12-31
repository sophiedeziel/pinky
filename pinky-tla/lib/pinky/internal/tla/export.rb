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
      # Pinky can't work that out yet, it writes their parts in this spec, and `notes` says so (#186). `uses` are the files of those that it
      # connects to.
      Export = Data.define(:name, :tla, :cfg, :gaps, :remarks, :untried, :notes, :uses) do
        # @implements Export

        # `modules` has to be every module of the app. `folder` is the app's, for the places in its code, and `bounds` say how
        # many steps TLC plays, and with how many ids of each kind. `specs` are the folders to look for other specs in, the first one first.
        def self.of(aggregate, modules, folder:, bounds: Search::BOUNDS, solver: {}, specs: [])
          slice = Slice.of(aggregate, modules)
          others = Export::Others.new(slice, modules)
          beside = Export::Beside.new(specs, app: folder)
          specs = others.names.select { |name| beside.file(Export::Others.written(name)) }
          there = specs - others.partners
          obstacle = others.obstacle(modules.map { |mod| mod.name.to_s }.select { |name| beside.file(Export::Others.written(name)) }) if there.any?
          notes = Export.notes(others, there, obstacle, beside) + Export.partners(Export::Others.home(aggregate), specs - there, beside)
          write = lambda do |used, read, more = []|
            Export.followed(aggregate) do
              Prover::Solver.open(**solver) { |z3| Export::Writer.new(used.any? ? others.connected(there) : slice, modules, Export::Code.new(z3, folder), bounds, used, more + notes, read).export }
            end
          end
          return write.call([], nil) if obstacle || specs.empty?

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

        # The specs of modules that use this one, and that it uses: it has its own copy of what it needs from them.
        def self.partners(home, names, beside)
          names.map do |name|
            file = beside.file(Export::Others.written(name))
            "#{home} and #{name} use each other, and TLA+ lets no two files use each other. So this file doesn't use #{file}: it has its own copy of what it " \
              "needs from there, and Pinky compares each copy with #{file}."
          end
        end

        # What a person has to know of the other modules' specs, beside what is in this one.
        def self.notes(others, there, obstacle, beside)
          files = there.map { |name| beside.file(Export::Others.written(name)) }
          notes = others.nowhere.map { |flow| "#{flow} touches nothing of its own module, so no spec has it whole, and its own rules are checked in none." }
          notes += others.names.filter_map do |name|
            file = beside.misnamed(Export::Others.written(name)) unless there.include?(name)
            "#{file} isn't used: the spec of #{name} has to be called #{Export::Others.written(name)}.tla, in that case." if file
          end
          return notes unless obstacle

          ["NOT CONNECTED to #{files.join(", ")}: #{obstacle}. Pinky can't work that out yet (#186), and refuses the",
           "connection until then. This file has its own copy of what it needs from there, and won't be updated by itself.",
           "Export it again into another folder once Pinky can connect it."].join(" ").then { |note| [note, *notes] }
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
