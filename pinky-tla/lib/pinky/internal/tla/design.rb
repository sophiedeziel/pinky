# frozen_string_literal: true

require_relative "design/allowed"
require_relative "design/printer"
require_relative "design/checks"
require_relative "design/runs"

module Pinky
  module Internal
    module TLA
      # pnk spec: checks the behaviour of a spec against its requirements, before any code (RFC 0016, "Checking a spec"). It reads
      # the spec with SANY, refuses what would make TLC check something else than the spec, and runs TLC. Besides the rules, TLC checks
      # each call part by part, the ASSUMEs of the specs that this one uses, and which conditions refuse a call (Checks). Pinky names each
      # action that never ran, each condition that never refused and each limit that was never tried. A rule about "eventually" is
      # checked again in a run without the bound on steps, and so is an action that never ran, to tell whether it needs more steps.
      # A rule about a run that holds is named with the fairness of Spec, which Pinky doesn't compare with the code, and the P of each
      # P ~> Q has to be true in some state, or the rule checked nothing (RFC 0030).
      #
      #   TLA::Design.new(java, modules).check("spec/Crossings.tla") # => a Design::Result, or raises NoAnswer
      class Design
        # In seconds, for each run of TLC. The run that tells whether an action needs more steps gets less: without the bound, its states may
        # never end.
        TIMEOUT = 600
        MORE_STEPS_TIMEOUT = 60
        # TLC counts a character above U+FFFF as two, and Ruby as one. A .cfg can't hold what SANY can't hand over either.
        WIDE = /[^\u0000-\uFFFF]/
        UNHELD = /[\u0000-\u0008\u000B\u000C\u000E-\u001F\uFFFE\uFFFF]/
        TEXT = /"(?:[^"\\]|\\.)*"/
        # What stands for the calls of other modules that the spec doesn't describe. There is nothing to check in it.
        NEIGHBOURS = "Neighbours_change"
        INSTALL = "install a release of Pinky from RubyGems, or Pinky from Git, unchanged, as Bundler does with a git: source. Then run pnk spec again."
        private_constant :WIDE, :UNHELD, :TEXT, :NEIGHBOURS, :INSTALL

        # What pnk spec found: exit code 0 or 1, what it says, and the text to save beside the spec.
        Result = Data.define(:exit_code, :lines, :next_step, :saved)

        # What a saved result says besides its verdict.
        Facts = Data.define(:steps, :states, :files, :revision)

        # `modules` are those of the app's code, which a spec connects to (TLA::Connection).
        def initialize(java, modules, timeout: TIMEOUT, more_steps_timeout: MORE_STEPS_TIMEOUT, revision: Build.revision)
          tools = Tools.new(java, library: Tools::LIBRARY)
          @reader = Reader.new(java, sany: SANY.new(java, tools:))
          @tlc = TLC.new(java, tools:)
          @modules = modules
          @timeout = timeout
          @more_steps_timeout = more_steps_timeout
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
          contents = Contents.of(read, connected: true)
          allowed = Allowed.new(read, contents, settings)
          allowed.check
          connection = Connection.new(read, @modules, listed(read, folder), reader: @reader)
          connection.check(folder)
          # TLC runs Init and Next alone, without fairness, unless the .cfg says SPECIFICATION Spec.
          fairness = allowed.whole? ? contents.fairness.map { |one| shown(one, folder) } : Array.new
          begin
            judge(spec, config, read, allowed, files, apart(read, connection), fairness)
          rescue TLC::OutOfTime => e
            raise out_of_time(spec, config, read, settings, allowed, e)
          end
        end

        private

        def judge(spec, config, read, allowed, files, apart, fairness)
          runs = Runs.new(read)
          steps = allowed.bound
          within = steps ? ", within #{Search::Result.counted(steps, "step")}" : ""
          # "Eventually" needs every state (RFC 0016): with a bound of five steps, a payment that is stuck after five looks as if it settles. It
          # is checked in a run of its own, with Spec, and no bound.
          eventually = allowed.eventually
          checks = Checks.new(read, rules: allowed.own_rules, bound: steps, deadlock: allowed.deadlock?, folder: File.dirname(spec), leads_to: eventually)
          bounded = with_checks(spec, config, files, checks, allowed.checked(checks.invariants, next_action: checks.next_action)) do |file, settings|
            @tlc.check(file, config: settings, timeout: @timeout, coverage: true)
          end
          states = TLC.states(bounded.messages)
          saved = Facts.new(steps:, states:, files:, revision: @revision)
          return broken(spec, bounded, runs, checks, within, saved) unless bounded.pass?

          notes = [*checks.never_refused(bounded.messages), *allowed.untried]
          apart = [*unprobed(config, checks.unprobed), *apart]
          never = runs.never_ran(bounded.messages)
          return never_ran(spec, config, read, allowed, never, within, [*noted(config, notes), *apart], saved, notes) if never.any?

          if eventually.any?
            unbounded = without_bound(spec, config, allowed, eventually)
            return stuck(spec, unbounded, runs, eventually, saved) unless unbounded.pass?

            unreached = checks.reaches.reject { |one| reached?(spec, config, files, checks, allowed, one) }
            return checked_nothing(spec, config, unreached, saved) if unreached.any?
          end

          seen = "TLC saw #{Search::Result.grouped(states.to_i)} states#{", and every state for #{eventually.join(", ")}" if eventually.any? && steps}."
          # \A reaches as far right as it can, so one of several is in parentheses.
          under = fairness.map { |one| fairness.size > 1 && one.start_with?("\\A") ? "(#{one})" : one }.join(" and ")
          held = eventually.map { |rule| "#{rule} holds, #{fairness.empty? ? "with no fairness." : "under #{under}. Pinky hasn't checked that fairness against the app."}" }
          lines = ["#{spec}: no rule is broken, and every action ran#{within}. #{seen}", *held, *noted(config, notes), *apart, *uncounted]
          Result.new(exit_code: 0, lines:, next_step: @revision ? "commit #{Saved.file(spec)} with the spec." : INSTALL,
                     saved: save(spec, 0, [], [], saved, notes, fairness: eventually.to_h { |rule| [rule, fairness] }))
        end

        # An expression as the spec writes it, on one line.
        def shown(expression, folder)
          place = expression.place or raise ArgumentError, "#{expression.form} at line #{expression.line} has no place"
          lines = File.readlines(File.join(folder, "#{place.unit}.tla"), encoding: "UTF-8").slice((place.line - 1)..(place.last_line - 1)) || []
          lines[-1] = lines.fetch(-1)[0, place.last_column].to_s
          lines[0] = lines.fetch(0)[(place.column - 1)..].to_s
          lines.join(" ").split.join(" ")
        end

        # Whether TLC finds a state where the P of a P ~> Q holds: a run of the design that reaches it (RFC 0030).
        def reached?(spec, config, files, checks, allowed, reach)
          with_checks(spec, config, files, checks, allowed.reach(reach.invariant)) { |file, settings| @tlc.check(file, config: settings, timeout: @timeout) }.broken == :invariant
        end

        # Its P is never true, so the P ~> Q holds and checks nothing. The cause is the design or the values of the .cfg, as for an action that
        # never ran.
        def checked_nothing(spec, config, unreached, saved)
          folder = File.dirname(spec)
          lines = unreached.map do |one|
            "#{File.join(folder, "#{one.unit}.tla")}:#{one.premise.line}: #{one.rule} checked nothing: no run of the design reaches #{shown(one.premise, folder)}."
          end
          Result.new(exit_code: 1, lines:, next_step: "make sure an action can reach it, or give #{config} values that do. If it can never happen, remove the rule.",
                     saved: save(spec, 1, [], [], saved, checked_nothing: unreached.map(&:rule).uniq))
        end

        # TLC checks the module of the checks, beside copies of the spec's files, with this text as its .cfg. What it says of them is said
        # of the spec.
        def with_checks(spec, config, files, checks, settings)
          Dir.mktmpdir("pinky-spec") do |scratch|
            files.each { |file| FileUtils.cp(file, File.join(scratch, File.basename(file))) if file.end_with?(".tla") }
            File.write(File.join(scratch, "#{checks.name}.tla"), checks.text)
            module_file = File.join(scratch, "#{checks.run}.tla")
            File.write(module_file, checks.root)
            config_file = File.join(scratch, File.basename(config))
            File.write(config_file, settings)
            begin
              yield module_file, config_file
            rescue TLC::OutOfTime
              raise
            rescue NoAnswer => e
              found = assumed(spec, config, checks, e) and raise found
              problem, next_step = e.message.gsub(module_file, spec).gsub("#{scratch}/", "#{File.dirname(spec)}/").split("\nNext: ", 2)
              ours = " #{checks.name} is the module that Pinky writes with its checks, so tell Pinky's maintainers, with the spec." if problem.to_s.include?("module #{checks.name}")
              raise NoAnswer.new("#{problem}#{ours}", next_step.to_s.delete_suffix("."))
            end
          end
        end

        # TLC ran out of time: how far it got, which actions made the most moves, and which values to lower first (#498). A busy machine
        # gives TLC less of its time, so this says how much it got.
        def out_of_time(spec, config, read, settings, allowed, stopped)
          runs = Runs.new(read)
          lines = ["#{spec}: TLC was stopped after #{stopped.timeout} s, before it had an answer. It got #{stopped.processor.round} s of processor time in those #{stopped.timeout} s."]
          lines << "Other programs had the rest of the processor, so TLC got less done than it could." if stopped.processor * 2 < stopped.timeout
          bound = allowed.bound
          if (progress = stopped.progress)
            of = " of the #{bound} that #{allowed.constraint} allows" if bound
            lines << "At its last count, it had reached step #{progress.step}#{of}, with #{Search::Result.grouped(progress.states)} states found, and #{Search::Result.grouped(progress.left)} " \
                     "whose moves it hadn't tried yet."
          end
          moves = runs.moves(stopped.messages)
          most = busiest(moves)
          lines << "The actions that made the most moves: #{most.map { |name, share| "#{name} (#{share}%)" }.join(", ")}." if most.any?
          NoAnswer.new(lines.join("\n"), out_of_time_next(spec, config, read, settings, allowed, weighed(runs, most)))
        end

        # How much fewer values of each constant would save: how many \E take their values from it in each action, by the action's share
        # of the moves. Without a coverage yet, each action counts the same.
        def weighed(runs, most)
          scores = Hash.new(0) #: Hash[String, Integer] # escape: Steep has to be told what the counts are of.
          weights = most.any? ? most : runs.actions.map { |name| [name, 1] } #: Array[[String, Integer]] # escape: Steep reads a list of lists.
          weights.each do |name, share|
            runs.constants([name]).each { |constant, count| scores[constant] += count * share }
          end
          scores
        end

        # The actions with the most moves, with their share in percent: the first, and up to two more that made a tenth of them or more.
        def busiest(moves)
          all = moves.values.sum
          return [] unless all.positive?

          moves.sort_by { |name, count| [-count, name] }.first(3).each_with_index.filter_map do |(name, count), at|
            [name, (100.0 * count / all).round] if at.zero? || count * 10 >= all
          end
        end

        # Fewer values first, for the constants that would save the most moves, and fewer steps last.
        def out_of_time_next(spec, config, read, settings, allowed, counts)
          sets = settings.given.each_value.select { |given| !given.arrow && given.of.nil? && given.value.is_a?(Array) && given.value.size > 1 && counts[given.name].positive? }
          lower = sets.sort_by { |given| [-counts[given.name], -given.value.size, given.line] }.first(3).map { |given| "#{given.name} (#{config}:#{given.line})" }
          values = "give fewer values to #{lower.size > 1 ? "#{lower.take(lower.size - 1).join(", ")} or #{lower.last}" : lower.first}" if lower.any?
          constraint = allowed.constraint
          line = read.root.definitions.find { |one| one.name == constraint }&.line
          steps = "lower the bound on steps in #{constraint} (#{spec}:#{line})" if constraint && line
          said = [values, steps].compact
          return "give TLC fewer values to try in #{config}. Then run pnk spec again." if said.empty?

          "#{said.join(", or ")}. Then run pnk spec again."
        end

        # A false ASSUME of a spec that this one uses, by its own place.
        def assumed(spec, config, checks, error)
          unit, line = checks.false_assumption(error.message)
          return unless unit

          file = File.join(File.dirname(spec), "#{unit}.tla")
          NoAnswer.new("#{file}:#{line}: this ASSUME is false with the values that #{config} gives. TLC checks only the ASSUMEs of the spec that it runs, " \
                       "so Pinky checks those of the specs that #{spec} uses.",
                       "correct the values in #{config}, or that ASSUME.")
        end

        # What isn't wrong and wasn't checked either: the conditions that never refused, and the limits that were never tried.
        def noted(config, notes)
          conditions = notes.filter_map { |note| "  #{File.join(File.dirname(config), note.to_s)}" if note.is_a?(Checks::Condition) }
          limits = notes.filter_map { |note| "  #{note}." if note.is_a?(Allowed::Untried) }
          lines = [] #: Array[String] # escape: Steep has to be told what an empty list is for.
          lines += ["No call was ever refused by these conditions. Either the design never lets them refuse, or the values in #{config} never go past them:", *conditions] if conditions.any?
          lines += ["These limits were never tried, since #{config} gives them smaller numbers:", *limits] if limits.any?
          lines
        end

        def unprobed(config, conditions)
          return [] if conditions.empty?

          ["Pinky can't tell whether these conditions ever refused a call, since each is inside another condition, such as \\/ or IF, and not in a list of /\\:",
           *conditions.map { |one| "  #{File.join(File.dirname(config), one.to_s)}" }]
        end

        # What the spec rests on that isn't wrong and isn't checked on the design either (TLA::Connection), and Neighbours_change, which stands
        # for calls that the spec doesn't describe (RFC 0016, "A call and a step").
        def apart(read, connection)
          unchecked = connection.unchecked
          lines = [] #: Array[String] # escape: Steep has to be told what an empty list is for.
          lines << "#{NEIGHBOURS} stands for calls of other modules that this spec doesn't describe, so those calls aren't checked on the design." if Runs.new(read).environment.include?(NEIGHBOURS)
          lines << "These rules of the specs that this one uses are about records that it doesn't have, so it can't check them: #{unchecked.join(", ")}." if unchecked.any?
          lines + connection.remarks.map { |remark| "Not checked on the design: #{remark}." }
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

        # A result without a revision or a release never counts (#180), and running pnk spec again can't change that.
        def uncounted
          return [] if @revision

          ["pnk check --strict won't count this result: this Pinky is neither a release nor a Git checkout without changes, so nobody could tell which build checked the spec."]
        end

        def stuck(spec, result, runs, eventually, saved)
          rule = eventually.one? ? eventually.first.to_s : "one of #{eventually.join(", ")}"
          lines = ["#{spec}: #{rule} is broken, with every state: this run never gets there.", *runs.run(result.messages)]
          Result.new(exit_code: 1, lines:, next_step: "say in Spec which actions have to happen, with fairness, or change the design so that every run gets there, or change #{rule}. Then run pnk spec again.",
                     saved: save(spec, 1, eventually, [], saved))
        end

        def broken(spec, result, runs, checks, within, saved)
          rule = broken_rule(result)
          call = checks.call(rule)
          return broken_call(spec, result, runs, call, within, saved) if call

          said = result.broken == :deadlock ? "the app can stop#{within}, and the .cfg doesn't say CHECK_DEADLOCK FALSE. The shortest run to there:" : "#{rule} is broken#{within}. The shortest run that breaks it:"
          lines = ["#{spec}: #{said}", *runs.run(result.messages)]
          last = lines.reverse.lazy.filter_map { |line| line[/\A  \d+\. (\S+)\z/, 1] }.first
          change = last && last != "Init" ? "change #{last} so that it refuses this, or change #{rule}" : "correct Init or #{rule}"
          Result.new(exit_code: 1, lines:, next_step: "#{change}. Then run pnk spec again.", saved: save(spec, 1, [rule], [], saved))
        end

        # A call that breaks an _ensures, or a rule of the spec between two parts of a flow, from the last state of the run.
        def broken_call(spec, result, runs, call, within, saved)
          where = call.part ? " after its part #{call.part}" : ""
          lines = ["#{spec}: a call of #{call.action} breaks #{call.check}#{where}#{within}. The shortest run to the state where that call is made:", *runs.run(result.messages)]
          Result.new(exit_code: 1, lines:, next_step: "change #{call.action} so that it refuses that call, or change #{call.check}. Then run pnk spec again.",
                     saved: save(spec, 1, [call.check], [], saved))
        end

        # With a bound, TLC runs again without it, for a short time: an action that runs then needs more steps. One that doesn't, when TLC
        # saw every state, never runs with these values.
        def never_ran(spec, config, read, allowed, never, within, said, saved, notes)
          more, none = allowed.bound ? more_steps(spec, config, read, allowed, never) : [[], never]
          others = Runs.new(read).environment & never
          lines = ["#{spec}: no rule is broken#{within}, but #{never.join(", ")} never ran."]
          lines << "#{more.join(", ")} ran only in longer runs: #{more.one? ? "it needs" : "they need"} more steps." if more&.any?
          if none&.any?
            lines << "#{none.join(", ")} never ran in any state that the values of #{config} reach. Either the design never allows #{none.one? ? "it" : "them"}, " \
                     "or these values never let #{none.one? ? "it" : "them"} run."
          end
          unless more && none
            lines << "Either the design never allows #{never.one? ? "it" : "them"}, or the values in #{config} never let #{never.one? ? "it" : "them"} run, or #{never.one? ? "it needs" : "they need"} more steps. " \
                     "Without the bound, TLC had no answer within #{@more_steps_timeout} s, so Pinky can't tell which."
          end
          if others.any?
            lines << "#{others.join(", ")} #{others.one? ? "is a call" : "are calls"} of another module. This spec tries only a few values for those, " \
                     "so #{others.one? ? "it" : "they"} may run in that module's own spec."
          end
          Result.new(exit_code: 1, lines: [*lines, *said], next_step: never_ran_next(config, allowed, never, more, none), saved: save(spec, 1, [], never, saved, notes))
        end

        def never_ran_next(config, allowed, never, more, none)
          raised = "raise the bound in #{allowed.constraint}, so that #{more.join(", ")} can run" if more&.any?
          return "#{raised}. Then run pnk spec again." if raised && none&.empty?

          left = none || never
          given = "give #{left.join(", ")} values in #{config} with which #{left.one? ? "it" : "each"} can run#{", or more steps" unless none}"
          "#{[raised, given].compact.join(", and ")}. If #{left.one? ? "it" : "one"} still never runs, correct the design."
        end

        # Those that ran without the bound, and those that didn't. Nil for both when TLC had no answer in time.
        def more_steps(spec, config, read, allowed, never)
          result = run(config, allowed.unbounded([])) { |file| @tlc.check(spec, config: file, timeout: @more_steps_timeout, coverage: true) }
          return [nil, nil] unless result.pass?

          still = Runs.new(read).never_ran(result.messages)
          [never - still, never & still]
        rescue NoAnswer
          [nil, nil]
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
          raise unless allowed.bound

          problem, = e.message.split("\nNext: ", 2)
          raise NoAnswer.new("Pinky can't tell whether #{eventually.join(", ")} #{eventually.one? ? "holds" : "hold"}: #{config} has a bound on steps, and these need every state. " \
                             "Without the bound, TLC had no answer:\n#{problem.to_s.gsub(/^/, "  ")}",
                             "give TLC fewer values to try in #{config}, so that it can see every state.")
        end

        def save(spec, exit_code, broken, never_ran, facts, notes = [], fairness: {}, checked_nothing: [])
          conditions = notes.filter_map { |note| note.to_s if note.is_a?(Checks::Condition) }
          limits = notes.filter_map { |note| note.name if note.is_a?(Allowed::Untried) }
          Saved.text(spec, exit_code:, broken:, never_ran:, never_refused: conditions, untried: limits, fairness:, checked_nothing:,
                           steps: facts.steps, states: facts.states, files: facts.files, revision: facts.revision)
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
