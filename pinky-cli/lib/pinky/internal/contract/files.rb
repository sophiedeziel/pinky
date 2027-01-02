# frozen_string_literal: true

module Pinky
  module Internal
    class Contract
      # The contract files of an app: contracts/, one per module (RFC 0022, "Where the files go"). Only contracts may be
      # there as .json, and one that isn't is never changed or removed.
      class Files
        FOLDER = "contracts"

        def initialize(folder)
          @folder = folder
          @files = ModuleFiles.new(folder, FOLDER, ".json")
        end

        # Raises if a contract of one of the app's modules can't be written, or if something else is in the folder. Returns
        # the texts there are, by the name of the module each is of.
        def check(modules)
          @files.check_names(modules)
          paths = modules.map { |mod| @files.path(mod.name.to_s) }
          @files.check_folders(paths)
          read((@files.all | paths.select { |path| @files.there?(path) }).to_h { |path| [path, (@files.read(path) if @files.plain?(path))] })
        end

        # The same for the files of another commit: their texts by path, with nil for what is no plain file.
        def read(texts) = texts.to_h { |path, text| known(path, text) }

        # Where the contract of the module of this name is.
        def path(name) = @files.path(name)

        def links = @files.links
        def closed = @files.closed

        # Writes the contracts of these checks. With `whole`, the modules are all that the app has, and the file of one that is
        # gone is removed. `lose` and `specs` are what Contract.write takes.
        def update(checks, modules, whole:, lose: {}, specs: {})
          before = check(modules)
          written = Contract.write(checks, before:, folder: @folder, lose:, specs:).to_h { |name, contract| [@files.path(name), readable(contract.to_s, name)] }
          gone = (before.keys - modules.map { |mod| mod.name.to_s }).map { |name| @files.path(name) } if whole
          # A module with another name can have the same file, as PdfExport has after PDFExport.
          @files.update(written, removed: gone.to_a - written.keys)
        end

        private

        # The next check reads this text before it runs, so one that can't be read would stop every check from then on.
        def readable(text, name)
          Contract.read(text, name) && text
        rescue Unreadable => e
          Internal.misdeclared "the contract of #{name} would be one that Pinky can't read back (#{e.message.lines.first.to_s.chomp.delete_suffix(".")})",
                               "report this to Pinky: it is a bug in Pinky, not in the app."
        end

        # The module that a file is of, and its text.
        def known(path, text)
          text = text&.dup&.force_encoding(Encoding::UTF_8)
          # As Pinky lays it out. Whether the rest is right, reading it tells.
          name = text&.scrub&.slice(/^  "module": "([^"]+)",\r?$/, 1)
          unless text && name
            Internal.misdeclared "#{path} isn't a contract that Pinky wrote, and only those are .json files in #{FOLDER}/", "move it to another folder, or remove it."
          end
          # A text's own line ends are escaped, so no line of a contract starts so.
          if text.scrub.match?(/^<<<<<<< /)
            raise Unreadable.new("#{path} has the marks of a merge conflict.", "take the file from the commit you compare with, and check again. Nobody edits it by hand.")
          end
          Contract.read(text, name)
          return [name, text] if @files.path(name) == path

          Internal.misdeclared "#{path} is the contract of #{name}, whose file is #{@files.path(name)}", "remove #{path}, or move it back there."
        end
      end
    end
  end
end
