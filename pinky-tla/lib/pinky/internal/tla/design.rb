# frozen_string_literal: true

require_relative "design/allowed"
require_relative "design/runs"

module Pinky
  module Internal
    module TLA
      # pnk spec: checks the behaviour of a spec against its requirements, before any code (RFC 0016, "Checking a spec"). It reads
      # the spec with SANY, refuses what would make TLC check something else than the spec, runs TLC, and names each action that
      # never ran. A rule about "eventually" is checked again in a run without the bound on steps.
      #
      #   TLA::Design.new(java, modules).check("spec/Crossings.tla") # => a Design::Result, or raises NoAnswer
      #
      # Not yet (#180): the checks on each call, part by part, the conditions that never refused, the limits that were never tried, and
      # the ASSUMEs of the specs that this one uses.
      class Design
        # Pinky's own module, with Blank, Sum, Count, NotCompared and NotFollowed.
        LIBRARY = File.expand_path("../../../../libexec/pinky", __dir__.to_s)
        # In seconds, for each run of TLC.
        TIMEOUT = 600
        # TLC counts a character above U+FFFF as two, and Ruby as one. A .cfg can't hold what SANY can't hand over either.
        WIDE = /[^\u0000-\uFFFF]/
        UNHELD = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]/
        TEXT = /"(?:[^"\\]|\\.)*"/
        INSTALL = "install Pinky from Git, unchanged, as Bundler does with a git: source, then run pnk spec again."
        private_constant :WIDE, :UNHELD, :TEXT, :INSTALL

        # What pnk spec found: exit code 0 or 1, what it says, and the text to save beside the spec.
        Result = Data.define(:exit_code, :lines, :next_step, :saved)

        # What a saved result says besides its verdict.
        Facts = Data.define(:steps, :states, :files, :revision)

        # `modules` are those of the app's code, which a spec connects to (TLA::Connection).
        def initialize(java, modules, timeout: TIMEOUT, revision: Build.revision)
          tools = Tools.new(java, library: LIBRARY)
          @reader = Reader.new(java, sany: SANY.new(java, tools:))
          @tlc = TLC.new(java, tools:)
          @modules = modules
          @timeout = timeout
          @revision = revision
        end

        # Raises NoAnswer when there is no answer about the spec: exit code 2.
        def check(spec)
          config = spec.sub(/\.tla\z/, ".cfg")
          raise NoAnswer.new("There is no #{config} beside #{spec}, with the values to try.", "write that file, as pnk export tla does.") unless File.file?(config)

          read = @reader.read(spec)
          folder = File.dirname(spec)
          files = [*read.modules.keys.map { |name| File.join(folder, "#{name}.tla") }.select { |file| File.file?(file) }, config]
          refuse_wide(files)
          settings = Export::Settings.new(config, File.read(config, encoding: "UTF-8"))
          allowed = Allowed.new(read, Contents.of(read, connected: true), settings)
          allowed.check
          Connection.new(read, @modules, listed(read, folder), reader: @reader).check(folder)
          judge(spec, config, read, allowed, files)
        end

        private

        def judge(spec, config, read, allowed, files)
          runs = Runs.new(read)
          steps = allowed.bound
          within = steps ? ", within #{Search::Result.counted(steps, "step")}" : ""
          # "Eventually" needs every state (RFC 0016): with a bound of five steps, a payment that is stuck after five looks as if it settles.
          eventually = steps ? allowed.eventually : Array.new
          bounded = run(config, eventually.any? ? allowed.without(eventually) : nil) { |file| @tlc.check(spec, config: file, timeout: @timeout, coverage: true) }
          states = TLC.states(bounded.messages)
          saved = Facts.new(steps:, states:, files:, revision: @revision)
          return broken(spec, bounded, runs, within, saved) unless bounded.pass?

          never = runs.never_ran(bounded.messages)
          return never_ran(spec, config, never, within, saved) if never.any?

          if eventually.any?
            unbounded = without_bound(spec, config, allowed, eventually)
            return stuck(spec, unbounded, runs, eventually, saved) unless unbounded.pass?
          end

          seen = "TLC saw #{Search::Result.grouped(states.to_i)} states#{", and every state for #{eventually.join(", ")}" if eventually.any?}."
          lines = ["#{spec}: no rule is broken, and every action ran#{within}. #{seen}", *uncounted]
          Result.new(exit_code: 0, lines:, next_step: @revision ? "commit #{Saved.file(spec)} with the spec." : INSTALL, saved: save(spec, 0, [], [], saved))
        end

        # TLC runs with the .cfg, or with this text in its place.
        def run(config, text)
          return yield(config) unless text

          Dir.mktmpdir("pinky-spec") do |scratch|
            file = File.join(scratch, File.basename(config))
            File.write(file, text)
            yield file
          end
        end

        # A result without a revision never counts (#180), and running pnk spec again can't change that.
        def uncounted
          return [] if @revision

          ["pnk check --strict won't count this result: this Pinky has no Git revision that it can establish, so nobody could tell which build checked the spec."]
        end

        def stuck(spec, result, runs, eventually, saved)
          rule = eventually.one? ? eventually.first.to_s : "one of #{eventually.join(", ")}"
          lines = ["#{spec}: #{rule} is broken, with every state: this run never gets there.", *runs.run(result.messages)]
          Result.new(exit_code: 1, lines:, next_step: "say in Spec which actions have to happen, with fairness, or change the design so that every run gets there, or change #{rule}. Then run pnk spec again.",
                     saved: save(spec, 1, eventually, [], saved))
        end

        def broken(spec, result, runs, within, saved)
          rule = broken_rule(result)
          said = result.broken == :deadlock ? "the app can stop#{within}, and the .cfg doesn't say CHECK_DEADLOCK FALSE. The shortest run to there:" : "#{rule} is broken#{within}. The shortest run that breaks it:"
          lines = ["#{spec}: #{said}", *runs.run(result.messages)]
          last = lines.reverse.lazy.filter_map { |line| line[/\A  \d+\. (\S+)\z/, 1] }.first
          change = last && last != "Init" ? "change #{last} so that it refuses this, or change #{rule}" : "correct Init or #{rule}"
          Result.new(exit_code: 1, lines:, next_step: "#{change}. Then run pnk spec again.", saved: save(spec, 1, [rule], [], saved))
        end

        def never_ran(spec, config, never, within, saved)
          names = never.join(", ")
          lines = ["#{spec}: no rule is broken#{within}, but #{names} never ran. Either the design never allows #{never.one? ? "it" : "them"}, " \
                   "or the values in #{config} never let #{never.one? ? "it" : "them"} run, or #{never.one? ? "it needs" : "they need"} more steps."]
          Result.new(exit_code: 1, lines:, next_step: "give #{names} values in #{config} with which #{never.one? ? "it" : "each"} can run, or more steps. If #{never.one? ? "it" : "one"} still never runs, correct the design.",
                     saved: save(spec, 1, [], never, saved))
        end

        # Which rule TLC found broken, by its own words.
        def broken_rule(result)
          said = result.messages.errors.map(&:text).join("\n")
          return "CHECK_DEADLOCK" if result.broken == :deadlock

          said[/(?:Invariant|Temporal properties?|Action property) (\w+) (?:is|was) violated/, 1] || (result.broken == :property ? "a rule about steps or runs" : "a rule")
        end

        def without_bound(spec, config, allowed, eventually)
          run(config, allowed.unbounded(eventually)) { |file| @tlc.check(spec, config: file, timeout: @timeout) }
        rescue NoAnswer => e
          problem, = e.message.split("\nNext: ", 2)
          raise NoAnswer.new("Pinky can't tell whether #{eventually.join(", ")} #{eventually.one? ? "holds" : "hold"}: #{config} has a bound on steps, and these need every state. " \
                             "Without the bound, TLC had no answer:\n#{problem.to_s.gsub(/^/, "  ")}",
                             "give TLC fewer values to try in #{config}, so that it can see every state.")
        end

        def save(spec, exit_code, broken, never_ran, facts)
          Saved.text(spec, exit_code:, broken:, never_ran:, steps: facts.steps, states: facts.states, files: facts.files, revision: facts.revision)
        end

        # The rules that the .cfg of each spec lists, for those that this one uses.
        def listed(read, folder)
          read.modules.keys.filter_map do |name|
            file = File.join(folder, "#{name}.cfg")
            [name, Export::Settings.new(file, File.read(file, encoding: "UTF-8")).rules.keys] if File.file?(file)
          end.to_h
        end

        def refuse_wide(files)
          files.each do |file|
            File.readlines(file, encoding: "UTF-8").each_with_index do |line, at|
              texts = line.scrub.scan(TEXT)
              wide = texts.join[WIDE] || (texts.join[UNHELD] if file.end_with?(".cfg"))
              next unless wide

              raise NoAnswer.new("#{file}:#{at + 1}: a text has #{format("U+%04X", wide.ord)}. TLC counts such a character in another way than Ruby, " \
                                 "so a rule about the length of a text could hold in the design and break in the code. A comment with quotes in it can cause this too.",
                                 "take that character out of the text.")
            end
          end
        end
      end
    end
  end
end
