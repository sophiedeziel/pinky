# frozen_string_literal: true

require_relative "module_files"

module Pinky
  module Internal
    # Writes the signatures of what an app declares, for Steep and for editors (RFC 0010): one file per module, in the
    # app's sig/pinky/. The same code gives the same bytes. It only writes text, so it needs no type tool.
    module Signatures
      FOLDER = "sig/pinky"

      # What a file of Pinky's starts with. The app may keep files of its own beside them, which are never touched.
      MARK = "# Written by Pinky"

      # Loads the app in `folder` with Pinky.load_app, and brings its files up to date. Raises before it writes anything if
      # the app isn't declared whole. An app whose app.rb requires more than its modules is loaded by that file first:
      # loading it again here runs nothing twice.
      def self.write(folder)
        modules = Layout.new(folder).load
        files(folder).check_names(modules)
        update(folder, modules, removed: gone(folder, modules))
      end

      # Brings the files of these modules up to date, and removes `removed`. Every text is made, and every file looked at,
      # before one is written.
      def self.update(folder, modules, removed: [])
        # escape: Steep doesn't narrow a Ruby module by the module it extends.
        wanted = modules.to_h { |mod| [files(folder).path(mod.name.to_s), ModuleText.new(_ = mod).to_s] }
        check(folder, modules)
        files(folder).update(wanted, removed:)
      end

      # Raises if something that Pinky didn't write is where the file of one of these modules goes.
      def self.check(folder, modules)
        files = files(folder)
        paths = modules.map { |mod| files.path(mod.name.to_s) }
        files.check_folders(paths)
        other = paths.find { |path| files.there?(path) && !ours?(files, path) }
        return unless other

        # Marks further down are written over, since the file still starts as Pinky's.
        if files.plain?(other) && files.read(other).start_with?("<<<<<<< ")
          Internal.misdeclared "#{other} has the marks of a merge conflict", "remove it: a check that passes writes it again."
        end
        Internal.misdeclared "#{other} isn't a file that Pinky wrote, and Pinky writes one there", "move it to sig/, or remove it."
      end

      # The files that Pinky wrote for modules which aren't among these, the whole app's. Compared as files, since a disk may
      # ignore case.
      def self.gone(folder, modules)
        files = files(folder)
        kept = modules.map { |mod| files.full(files.path(mod.name.to_s)) }
        files.all.select { |path| ours?(files, path) && kept.none? { |one| File.identical?(one, files.full(path)) } }
      end

      def self.files(folder) = ModuleFiles.new(folder, FOLDER, ".rbs")

      def self.ours?(files, path) = files.plain?(path) && File.binread(files.full(path), MARK.bytesize) == MARK
      private_class_method :ours?
    end
  end
end

require_relative "signatures/module_text"
