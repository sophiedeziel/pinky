# frozen_string_literal: true

require "fileutils"
require "json"

module Pinky
  module Internal
    module TLA
      # The last result of pnk spec, saved beside the spec with a fingerprint of all that it depends on: the files of the spec and of
      # those that it uses, its .cfg, and Pinky's revision (RFC 0016, "Checking a spec"). pnk check never runs pnk spec: it reads this,
      # without Java. Only a result that is current and has exit code 0 is a pass. A missing or stale one never is.
      #
      #   TLA::Saved.of("spec/Crossings.tla").pass?
      class Saved
        FORMAT = 1
        private_constant :FORMAT

        # `exit_code` is that of the saved result, or nil. `problem` says why it isn't a pass, or is nil. `fairness` has the fairness of Spec,
        # as the spec writes it, for each rule about a run that holds under it (RFC 0030).
        State = Data.define(:state, :exit_code, :problem, :next_step, :fairness) do
          # @implements State

          def initialize(state:, exit_code:, problem:, next_step:, fairness: {}) = super

          def pass? = state == :current && exit_code == 0
        end

        # Where the result of a spec is saved.
        def self.file(spec) = spec.sub(/\.tla\z/, ".result.json")

        # The text to save: the same files and the same build give the same text, with no time, no path and no machine. `files` are
        # the paths of what the result depends on, all in the spec's folder. `fairness` has each rule about a run that holds, with the fairness
        # that it holds under, and `checked_nothing` each P ~> Q whose P no run reaches.
        def self.text(spec, exit_code:, broken:, never_ran:, steps:, states:, files:, revision:, never_refused: [], untried: [], fairness: {}, checked_nothing: [])
          folder = File.dirname(spec)
          hashes = files.map { |file| File.basename(file) }.uniq.sort.to_h { |name| [name, Digest::SHA256.file(File.join(folder, name)).hexdigest] }
          saved = { format: FORMAT, spec: File.basename(spec, ".tla"), exit_code:, broken: broken.sort, never_ran: never_ran.sort, never_refused:, untried: untried.sort,
                    checked_nothing: checked_nothing.sort, fairness: fairness.sort.to_h, steps:, states:, pinky: revision, files: hashes }
          "#{JSON.pretty_generate(saved)}\n"
        end

        # Writes it in one move, so that a run that is stopped leaves the file as it was.
        def self.write(spec, text)
          file = file(spec)
          fresh = "#{file}.#{Process.pid}.new"
          begin
            File.write(fresh, text)
            File.rename(fresh, file)
          ensure
            FileUtils.rm_f(fresh)
          end
          file
        end

        # The state of what is saved for `spec`, for the Pinky with this revision.
        def self.of(spec, revision: Build.revision)
          file = file(spec)
          return missing(spec) unless File.file?(file)

          saved = read(file) or return unreadable(file)
          code = saved["exit_code"]
          stale = changed(File.dirname(spec), saved["files"])
          return state(:stale, code, "#{file} is about #{stale}, which changed since.", "run pnk spec #{saved["spec"]} again.") if stale
          return without_revision(file, code, saved["pinky"]) unless revision && saved["pinky"]
          return state(:stale, code, "#{file} was checked with another build of Pinky (#{saved["pinky"]}).", "run pnk spec #{saved["spec"]} again.") if saved["pinky"] != revision

          return state(:current, code, fairness: saved["fairness"] || {}) if code == 0

          problem, next_step = not_passed(file, saved)
          state(:current, code, problem, next_step)
        end

        def self.state(state, exit_code, problem = nil, next_step = nil, fairness: {}) = State.new(state:, exit_code:, problem:, next_step:, fairness:)

        def self.missing(spec)
          state(:missing, nil, "#{spec} has no saved result of pnk spec, so its design isn't known to hold.", "run pnk spec #{File.basename(spec, ".tla")}.")
        end

        def self.unreadable(file) = state(:unreadable, nil, "#{file} isn't a result that pnk spec wrote.", "remove it, then run pnk spec again.")

        def self.without_revision(file, code, saved)
          which = saved ? "the Pinky that reads it has" : "it was checked with a Pinky that has"
          state(:no_revision, code, "#{file} never counts: #{which} neither a release version nor a Git revision that Pinky can establish, so nobody can tell which build checked the spec.",
                "install a release of Pinky from RubyGems, or Pinky from Git, unchanged, as Bundler does with a git: source. Then run pnk spec again.")
        end

        def self.not_passed(file, saved)
          broken = [*saved["broken"], *saved["never_ran"].to_a.map { |name| "#{name} never ran" }, *saved.fetch("checked_nothing", []).map { |name| "#{name} checked nothing" }]
          ["#{file} says that the design doesn't hold: #{broken.join(", ")}.", "correct the spec, then run pnk spec #{saved["spec"]} again."]
        end

        # The first file whose text isn't the one that was checked, or nil.
        def self.changed(folder, files)
          files.find { |name, hash| !File.file?(File.join(folder, name)) || Digest::SHA256.file(File.join(folder, name)).hexdigest != hash }&.first
        end

        # What the file says, when it has every part that this version writes, each of the right kind. `never_refused` has each condition that no call
        # ever refused, and `untried` each limit that the .cfg made smaller: neither makes it fail. A result written before RFC 0030 has no
        # `checked_nothing` and no `fairness`.
        def self.read(file)
          saved = JSON.parse(File.read(file, encoding: "UTF-8"))
          return unless saved.is_a?(Hash) && saved["format"] == FORMAT && saved["spec"].is_a?(String) && [0, 1].include?(saved["exit_code"])
          return unless saved["files"].is_a?(Hash) && saved["files"].any? && saved["files"].all? { |name, hash| plain?(name) && hash.is_a?(String) }
          return unless [saved["broken"], saved["never_ran"], saved["never_refused"], saved["untried"]].all? { |names| names.is_a?(Array) && names.all?(String) }
          return unless saved["pinky"].nil? || saved["pinky"].is_a?(String)
          return unless saved.fetch("checked_nothing", []).then { |names| names.is_a?(Array) && names.all?(String) }
          return unless (saved["fairness"] || {}).then { |all| all.is_a?(Hash) && all.all? { |_, each| each.is_a?(Array) && each.all?(String) } }

          saved
        rescue JSON::ParserError, EncodingError, SystemCallError
          nil
        end

        # A file of the spec's folder, and no path elsewhere.
        def self.plain?(name) = name.is_a?(String) && !name.empty? && File.basename(name) == name && !name.start_with?(".")
        private_class_method :state, :missing, :unreadable, :without_revision, :not_passed, :changed, :read, :plain?
      end
    end
  end
end
