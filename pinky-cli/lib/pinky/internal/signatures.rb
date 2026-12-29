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

      # What stopped a run that had changed some files already, which it names: the next run finds nothing wrong with those.
      class Unfinished < StandardError
        def initialize(error, done)
          super("#{error.message.delete_suffix(".")}. Before that, this run changed #{done.join(", ")}")
        end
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

        replace(folder, wanted.slice(*created, *updated), removed)
        Written.new(created:, updated:, removed:)
      end

      # Raises if two of the app's modules would have the same file.
      def self.check_names(modules)
        path, same = modules.group_by { |mod| path(mod) }.find { |_, found| found.size > 1 }
        return unless same

        Internal.misdeclared "#{same.map(&:name).join(" and ")} would have their signatures in one file, #{path}", "rename one of them."
      end

      # Raises if something that Pinky didn't write is where the file of one of these modules goes. A folder that is a link
      # leads to files that may be another app's, so nothing is written or removed through one.
      def self.check(folder, modules)
        paths = modules.map { |mod| path(mod) }
        link = [FOLDER, *paths.map { |path| File.dirname(path) }].flat_map { |inside| above(inside) }.find { |inside| File.symlink?("#{folder}/#{inside}") }
        if link
          Internal.misdeclared "#{link} is a link, and Pinky writes and removes files only in the app's own folders", "put a folder there in place of the link."
        end

        paths.each do |path|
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

      # `sig`, then `sig/pinky`, and so on.
      def self.above(inside) = inside.split("/").then { |parts| parts.each_index.map { |last| parts.take(last + 1).join("/") } }
      private_class_method :above

      # Also a link that leads nowhere.
      def self.there?(file) = File.exist?(file) || File.symlink?(file)
      private_class_method :there?

      # Pinky writes plain files, so a link is someone's own.
      def self.ours?(file) = File.file?(file) && !File.symlink?(file) && File.binread(file, MARK.bytesize) == MARK
      private_class_method :ours?

      # Every text is written beside its place first, under a name that no type checker reads, so what most often fails, such
      # as a full disk, fails before any file has changed. And a file is whole at every moment, also when the program is killed.
      def self.replace(folder, texts, removed)
        # escape: an empty list doesn't say what it will hold.
        done = [] #: Array[String]
        beside = texts.to_h { |path, _| [path, "#{folder}/#{path}.#{SecureRandom.hex(8)}.new"] }
        begin
          texts.each do |path, text|
            FileUtils.mkdir_p(File.dirname("#{folder}/#{path}"))
            File.binwrite(beside.fetch(path), text)
          end
          beside.each { |path, file| File.rename(file, "#{folder}/#{path}") and done << path }
          removed.each { |path| File.delete("#{folder}/#{path}") and done << "#{path} (removed)" }
        rescue SystemCallError => e
          raise done.empty? ? e : Unfinished.new(e, done)
        ensure
          beside.each_value { |file| FileUtils.rm_f(file) }
        end
      end
      private_class_method :replace
    end
  end
end

require_relative "signatures/module_text"
