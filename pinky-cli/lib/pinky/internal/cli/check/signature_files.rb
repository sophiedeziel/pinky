# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Check
        # What a check does with the app's signatures in sig/pinky/ (RFC 0010). Only a check that passes writes them. One that
        # finds a file out of date writes it and fails, since a type checker may have read an old picture of the app.
        class SignatureFiles
          # `name` is the module that the check was asked for, or nil for the whole app. A check of one module writes its file
          # and removes none, as for contracts (RFC 0022). Raises Failure for what is in the way, before a long check runs.
          def initialize(name)
            @whole = name.nil?
            all = App.modules
            Signatures.files(App.folder).check_names(all)
            @modules = all.select { |mod| @whole || mod.name == name }
            Signatures.check(App.folder, @modules)
          rescue ArgumentError, SystemCallError => e
            problem, next_step = Check.told(e, "correct that, then run this again.")
            raise Failure.new(Check.short(problem), next_step)
          end

          # Tells the verdict what was written, or why it couldn't be.
          def update(verdict)
            return unless verdict.own_code == DONE

            removed = Signatures.gone(App.folder, @modules) if @whole
            verdict.wrote(Signatures.update(App.folder, @modules, removed: removed || []))
          rescue Violation, StandardError, ScriptError => e
            problem, next_step = Check.told(e, "correct that, then run pnk check again.")
            verdict.not_written("Every rule passes, but the signatures in #{Signatures::FOLDER}/ can't be written: #{problem.delete_suffix(".")}.\nNext: #{next_step}")
          end
        end
      end
    end
  end
end
