# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # What a check does with the app's contracts (RFC 0008, RFC 0022). Only a check that passes writes them, and a changed
        # one fails nothing: what changed is for a reviewer, and for `pnk diff`.
        class ContractFiles
          # `name` is the module that the check was asked for, or nil for the whole app. Raises Failure for what is in the way,
          # before a long check runs.
          def initialize(name)
            @whole = name.nil?
            @modules = App.modules
            @files = Contract::Files.new(App.folder)
            @files.check(@modules)
          rescue ArgumentError, Contract::Unreadable, SystemCallError => e
            problem, next_step = Check.told(e, "correct that, then run this again.")
            raise Failure.new(Check.short(problem), next_step)
          end

          # Tells the verdict what was written, or why it couldn't be. A contract can't say yet that a search left inputs out
          # (RFC 0023, #233), so the modules of such a search get none, and a file they have stays as it is.
          def update(verdict)
            return unless verdict.code == DONE

            check_unedited
            # The search that the levels rest on: a call that only the proof made in part counts too.
            in_part, whole = verdict.checks.partition { |check| check.levels.search.left_out.any? }
            left = in_part.flat_map(&:modules)
            # escape: Steep doesn't narrow a Ruby module by the module it extends.
            checks = whole.map { |check| Contract::Check.new(modules: (_ = check.modules), search: check.search, proof: check.proof) }
            verdict.recorded(@files.update(checks, @modules, whole: @whole), left:, kept: @files.of(left))
          rescue Violation, StandardError, ScriptError, SystemStackError => e
            problem, next_step = Check.told(e, "correct that, then run pnk check again.")
            verdict.not_written("Every rule passes, but the contract files in #{Contract::Files::FOLDER}/ can't be written: #{problem.delete_suffix(".")}.\nNext: #{next_step}")
          end

          private

          # Of any module: a constant may name one from another module's file.
          def check_unedited
            edited = App.edited
            return if edited.empty?

            Internal.misdeclared "#{edited.join(", ")} changed while this check ran, so it checked other code than there is now",
                                 "run pnk check again, and leave the files under app/ as they are until it ends."
          end
        end
      end
    end
  end
end
