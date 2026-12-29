# frozen_string_literal: true

require "fileutils"
require "securerandom"

module Pinky
  module Internal
    # Writes the signatures of what an app declares, for Steep and for editors (RFC 0010): one file per module, in the
    # app's sig/pinky/. The same code gives the same bytes. It only writes text, so it needs no type tool.
    module Signatures
      FOLDER = "sig/pinky"

      # What a file of Pinky's starts with. The app may keep files of its own beside them, which are never touched.
      MARK = "# Written by Pinky"

      # What a run did, as paths from the app's folder.
      Written = Data.define(:created, :updated, :removed) do
        # @implements Written

        def changed? = [created, updated, removed].any?(&:any?)

        # Whether Steep could have read an old picture of the app. A file that was missing hid nothing.
        def stale? = updated.any? || removed.any?
      end

      # Loads the app in `folder` with Pinky.load_app, and brings its files up to date. Raises before it writes anything if
      # the app isn't declared whole. An app whose app.rb requires more than its modules is loaded by that file first:
      # loading it again here runs nothing twice.
      def self.write(folder)
        modules = Layout.new(folder).load
        check_names(modules)
        update(folder, modules, removed: gone(folder, modules))
      end

      # Brings the files of these modules up to date, and removes `removed`. Every text is made, and every file looked at,
      # before one is written. A file that hasn't changed isn't written again.
      def self.update(folder, modules, removed: [])
        # escape: Steep doesn't narrow a Ruby module by the module it extends.
        wanted = modules.to_h { |mod| [path(mod), ModuleText.new(_ = mod).to_s] }
        check(folder, modules)
        updated, created = wanted.keys.partition { |path| File.exist?("#{folder}/#{path}") }
        updated.reject! { |path| File.binread("#{folder}/#{path}") == wanted.fetch(path).b }

        (created + updated).each { |path| replace("#{folder}/#{path}", wanted.fetch(path)) }
        removed.each { |path| File.delete("#{folder}/#{path}") }
        Written.new(created:, updated:, removed:)
      end

      # Raises if two of the app's modules would have the same file.
      def self.check_names(modules)
        path, same = modules.group_by { |mod| path(mod) }.find { |_, found| found.size > 1 }
        return unless same

        Internal.misdeclared "#{same.map(&:name).join(" and ")} would have their signatures in one file, #{path}", "rename one of them."
      end

      # Raises if something that Pinky didn't write is where the file of one of these modules goes.
      def self.check(folder, modules)
        modules.map { |mod| path(mod) }.each do |path|
          next if !there?("#{folder}/#{path}") || ours?("#{folder}/#{path}")

          Internal.misdeclared "#{path} isn't a file that Pinky wrote, and Pinky writes one there",
                               "move it to sig/, or remove it."
        end
      end

      # The files that Pinky wrote for modules which aren't among these, the whole app's. Compared as files, since a disk may
      # ignore case.
      def self.gone(folder, modules)
        kept = modules.map { |mod| "#{folder}/#{path(mod)}" }
        Dir.glob("#{FOLDER}/**/*.rbs", base: folder).sort.select do |path|
          file = "#{folder}/#{path}"
          ours?(file) && kept.none? { |one| File.identical?(one, file) }
        end
      end

      # A module's file, named as its contract's is (RFC 0022). Only an app that doesn't use load_app has a nested module.
      def self.path(mod) = "#{FOLDER}/#{mod.name.to_s.split("::").map { |name| Names.snake(name) }.join("/")}.rbs"
      private_class_method :path

      # Also a link that leads nowhere.
      def self.there?(file) = File.exist?(file) || File.symlink?(file)
      private_class_method :there?

      # Pinky writes plain files, so a link is someone's own.
      def self.ours?(file) = File.file?(file) && !File.symlink?(file) && File.binread(file, MARK.bytesize) == MARK
      private_class_method :ours?

      # The file is whole at every moment, also when the program is killed: the text is written beside it first, under a name
      # that no type checker reads.
      def self.replace(file, text)
        FileUtils.mkdir_p(File.dirname(file))
        beside = "#{file}.#{SecureRandom.hex(8)}.new"
        begin
          File.binwrite(beside, text)
          File.rename(beside, file)
        ensure
          FileUtils.rm_f(beside)
        end
      end
      private_class_method :replace
    end
  end
end

require_relative "signatures/module_text"
