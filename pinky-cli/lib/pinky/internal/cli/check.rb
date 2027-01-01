# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # `pnk check [MODULE]`: searches and proves the app, and says what it found (RFC 0007, RFC 0008).
      module Check
        # Also needs every row of each spec done, nothing outside it, and a pnk spec that passed on it as it is now (RFC 0016).
        STRICT = "--strict"

        # What one search and its proof found. `modules` are those that take their levels from it, and `progress` has what
        # each call cost.
        Checked = Data.define(:modules, :together, :proof, :progress) do
          # @implements Checked

          def levels = proof.levels
          def search = proof.search

          # The states that the search reached, and that search, for a comparison with a spec by real calls (#183). Without
          # a search, it has none.
          def reached = proof.reached

          # The rules judged here: one of another module, which flows link to these, may be judged under other bounds.
          def rules = levels.rules.select { |rule| own?(rule.on) }
          def vacuous = levels.vacuous.select { |found| own?(found.on) }
          def claims = proof.claims.select { |claim| own?(claim.on) }

          def own?(declared) = modules.any? { |mod| Contract.in?(declared, mod) }

          # What to do about calls that no run accepted or made, when `cause` may have hidden them (Vacuous). More steps come
          # first: they show longer runs, where more of a kind makes every step larger. Trying only the limits of the inputs
          # lets a search go further, at a price, so the price is said, and so is that of trying more again (RFC 0017). But when
          # inputs were left out, the missing one may be among them, so `inputs:` comes before all else (RFC 0023).
          def further(cause)
            now = { steps: bounds.steps, per_kind: bounds.per_kind, states: Levels.grouped(bounds.states) }
            raised = cause.filter_map { |name| "#{name}: above #{now[name]}" if now.key?(name) }
            raise_bounds = raised.empty? ? "" : "raise #{raised.join(" or ")} in pinky.yml.#{limits_only}"
            inputs = search.raise_inputs if cause.include?(:inputs)
            if inputs
              then_bounds = " If that doesn't help, check the guards and the limits of the inputs. If they are right, #{raise_bounds}" if raised.any?
              return bounds.next_step("#{inputs}#{then_bounds}", bound: true)
            end

            "check the guards and the limits of the inputs. If they are right, #{bounds.next_step(raise_bounds, bound: raised.any?).delete_suffix(" Otherwise, ")}"
          end

          def bounds = search.bounds

          # Only where some input has two limits does it leave any value out.
          def limits_only
            return if bounds.field_limits? || together.none? { |mod| Check.called(mod).any? { |called| two_limits?(called) } }

            " If the search then stops early, values: field_limits lets it go further, and gives up the values between an input's two limits."
          end

          def two_limits?(called)
            # escape: Steep doesn't narrow the union by the comparison.
            fields = called < Flow ? (_ = called).plan.input.fields : (_ = called).input.fields
            fields.any? { |field| field.min && field.max }
          end
        end

        # Returns the exit code.
        def self.run(arguments)
          stoppable do
            asked = Document.asked(arguments)
            next Document.print("check") { Facts.new(judge(asked)).to_h.tap { @showing = true } } if asked

            # Copies made before the app loads: whatever its code does to $stdout, $stderr or their file descriptors, the
            # report still reaches where they went (#415).
            outputs = [$stdout, $stderr]
            out = $stdout.dup
            err = $stderr.dup
            begin
              verdict = judge(arguments)
              @showing = true
              show(outputs, out, short(Report.new(verdict).to_s))
              show(outputs, err, short(verdict.no_answer.to_s)) if verdict.code == NO_ANSWER
              verdict.code
            ensure
              out.close
              err.close
            end
          end
        end

        # What the app printed before comes first. It may have closed an output: the copy is still open.
        def self.show(outputs, copy, text)
          outputs.each do |output|
            output.flush
          rescue IOError, SystemCallError
            next
          end
          copy.puts text
          copy.flush
        end
        private_class_method :show

        # Ctrl-C stops the app's code as its time limit does, once it is out of Pinky's hooks (#312). Ruby's own Interrupt
        # can land in one, and then Ruby ends with "exception reentered". pnk then ends as the signal ends any program, with a
        # short message in place of Ruby's. Code that rescues every stop would keep it running, so a second Ctrl-C ends pnk
        # at once.
        #
        # Ctrl-C reaches Z3 too, which ends at once. Pinky may ask it again before its own stop arrives, and then fails with
        # a message about Z3 (#461). A failure after Ctrl-C comes from the stop, so it gets the same message.
        def self.stoppable
          @ended = nil
          @showing = false
          before = trap("INT") { Prover::TimeLimit.interrupted? ? interrupted : Prover::TimeLimit.interrupt }
          begin
            yield
          rescue Interrupt, Failure
            raise unless Prover::TimeLimit.interrupted?

            warn stopped(@ended, @showing)
            $stderr.flush
            $stdout.flush
            interrupted
          ensure
            trap("INT", before || "DEFAULT")
          end
        end

        # What a stop with Ctrl-C leaves, after a check that ended with this verdict, or nil. `showing` once the report may have
        # begun to print.
        def self.stopped(ended, showing)
          return "The check was stopped with Ctrl-C, so it has no answer, and wrote no contract and no signatures.\nNext: run pnk check again, and let it end." unless ended

          wrote = if ended.contracts
                    "It passed, and its signatures and contracts are up to date."
                  elsif ended.unwritten
                    "It passed, but some of its signatures or contracts couldn't be written."
                  elsif ended.signatures&.stale?
                    "Its signatures didn't match the app's code, so it brought them up to date. It wrote no contract."
                  else
                    "It wrote no contract and no signatures."
                  end
          if showing
            return "The check was stopped with Ctrl-C while it showed the report, so the report may be cut short. #{wrote}\nNext: run pnk check again to see the whole report."
          end

          "The check was stopped with Ctrl-C after it ended, so it shows no report. #{wrote}\nNext: run pnk check again to see the report."
        end

        def self.interrupted
          trap("INT", "SYSTEM_DEFAULT")
          Process.kill("INT", Process.pid)
          sleep
        end
        private_class_method :stoppable, :stopped, :interrupted

        # Checks the app, and writes what a check that passes writes.
        def self.judge(arguments)
          strict = arguments.include?(STRICT)
          name, *rest = arguments - [STRICT]
          if rest.any? || name&.start_with?("-") || arguments.count(STRICT) > 1
            raise Failure.new("pnk check takes the name of one module, or nothing, and --strict.", "write pnk check, or pnk check and a module's name, with --strict to also need every row of its spec done.")
          end

          # From before the app loads until the program ends, also in the app's threads and its at_exit: none may end or split
          # the program, before the report is out or after it, and so decide the exit code (#319, #415). pnk check owns its
          # process.
          require "pinky/internal/proof/ending"
          Proof::Ending.refuse
          load_app
          judged(name, strict)
        end
        private_class_method :judge

        def self.judged(name, strict = false)
          # Before anything runs: the check itself loads what was left to autoload.
          unloaded = App.unloaded
          # escape: Steep takes a variable that starts with nil, and is set in a block, for nil.
          signatures = nil #: SignatureFiles?
          # escape: the same.
          contracts = nil #: ContractFiles?
          checks = listening do
            planned = planned(name)
            unless planned.any? { |one| one.together.any? { |mod| calls?(mod) } }
              raise Failure.new("#{name || "The app"} exposes no operation and no flow, so there is nothing to check.",
                                "name one after exposes, in the module's file.")
            end
            # Before the search, since they refuse a file that Pinky didn't write.
            signatures = SignatureFiles.new(name)
            contracts = ContractFiles.new(name)
            results(planned)
          end

          # The app's code may have rescued the stop, and gone on to an answer.
          raise Interrupt if Prover::TimeLimit.interrupted?

          # The comparison with each spec starts from the states that the search reached (#183).
          conformance = undisturbed { Conformance.of(checks) }
          raise Interrupt if Prover::TimeLimit.interrupted?

          # After the search, since it is then that pnk has loaded all that it loads.
          verdict = Verdict.new(checks, unloaded, Libraries.unrequired, conformance:, strict:)
          # The check has its answer. Ctrl-C waits until the files are written, since a stop between two of them would leave
          # some old and some new (#420). Then it says what was written. A second Ctrl-C still ends pnk at once.
          Thread.handle_interrupt(Interrupt => :never) do
            @ended = verdict
            signatures&.update(verdict)
            contracts&.update(verdict)
          end
          verdict
        end
        private_class_method :judged

        # The app's own files by their paths from its folder, as when it doesn't load.
        def self.short(text) = App.text(text).gsub("#{App.folder}/", "")

        # Loads the app, and what only the commands that check it need, before they listen for files.
        def self.load_app
          App.load
          require "pinky/internal/proof"
          Settings.warm_up(App.folder)
        end

        # The checks that the block makes. Finding out what to search looks up what the modules expose, and that reads a file
        # which was left to autoload, before any proof listens. So this listens from before the first look-up until the last
        # check ends, and a file that was read leaves none of them an answer (#243).
        def self.listening
          checks, file, changed = Proof.noting_changes { yield }
          return checks unless file || changed

          # A proof that heard the same has said so already.
          why = Proof.disturbed(file)
          checks.map { |check| check.levels.unsteady == why ? check : check.with(proof: Proof.unanswered(check.proof, file)) }
        end

        # What each of these searches and its proof found.
        def self.results(planned) = undisturbed { planned.map { |one| check(one) } }

        # The searches to run, for the whole app or for one module of it.
        def self.planned(name, command = "check")
          modules = App.modules
          raise Failure.new("The app has no module, so there is nothing to check.", "write one under app/, as pnk new does.") if modules.empty?

          searches = App.settings.searches
          if name
            mod = modules.find { |one| one.name == name } || no_module(name, modules, command)
            searches = searches.filter_map { |one| one.with(modules: [mod]) if one.modules.include?(mod) }
          end
          searches
        end

        def self.no_module(name, modules, command)
          meant = Names.closest(name, modules.map { |mod| mod.name.to_s.to_sym })
          raise Failure.new("The app has no module #{name}#{meant ? ". Did you mean #{meant}?" : "."}",
                            "write one of #{modules.map(&:name).join(", ")}, or pnk #{command} for all of them.")
        end
        private_class_method :no_module

        # The operations and the flows that a module exposes to everyone, which the search calls. It never calls a listing.
        def self.called(mod)
          # escape: a module says what a name stands for in a private method, as its calls do.
          home = _ = mod
          mod.exposes.map { |name| home.__send__(:_operation, name) }.reject { |called| called < Listing }
        end

        def self.calls?(mod) = called(mod).any?
        private_class_method :calls?

        # `levels:` is left out, so that the proof makes every search itself, while it listens for a file that the app's code
        # reads (#229).
        def self.check(planned)
          progress = Progress.new(planned, (App.modules - planned.together).select { |mod| calls?(mod) })
          # escape: Steep doesn't narrow a Ruby module by the module it extends.
          proof = Proof.run(*(_ = planned.together), bounds: planned.bounds, watch: progress)
          Checked.new(modules: planned.modules, together: planned.together, proof:, progress:)
        end
        private_class_method :check

        # Runs the check, with an `exit` of another thread kept until it ends. Ruby raises it in this thread, and there the
        # search would take it for the app's code that ends the program: a finding, and exit code 1 (RFC 0011). Not in a
        # thread of its own, whose smaller stack could change what the app's code comes to.
        def self.undisturbed
          Thread.handle_interrupt(SystemExit => :never) { yield }
        rescue Prover::SolverMissing, Prover::SolverFault => e
          problem, next_step = told(e, "correct that, then run this again.")
          raise Failure.new(problem, next_step)
        rescue Violation, StandardError, ScriptError, NoMemoryError, SystemStackError => e
          problem, next_step = told(e, "if the app's own code doesn't explain it, report this to Pinky.")
          raise Failure.new(short("The app can't be checked: #{problem} (#{e.class})"), short(next_step))
        end
        private_class_method :undisturbed

        # Pinky's own messages end with a next step already.
        def self.told(error, otherwise)
          problem, next_step = error.message.split("\nNext: ", 2)
          [problem.to_s, next_step || otherwise]
        end
      end
    end
  end
end

require "pinky/internal/prover/time_limit"
require_relative "check/progress"
require_relative "check/calls"
require_relative "check/conformance"
require_relative "check/verdict"
require_relative "check/report"
require_relative "check/facts"
require_relative "check/signature_files"
require_relative "check/contract_files"
