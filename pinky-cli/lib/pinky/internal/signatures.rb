# frozen_string_literal: true

require "fileutils"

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
        wanted = Layout.new(folder).load.to_h { |mod| ["#{FOLDER}/#{Names.snake(mod).name}.rbs", ModuleText.new(mod).to_s] }
        found = Dir.glob("#{FOLDER}/*.rbs", base: folder).sort.to_h { |path| [path, File.binread("#{folder}/#{path}")] }
        wanted.each_key { |path| check_ours(path, found[path]) }

        changed = wanted.reject { |path, text| found[path] == text.b }
        removed = found.select { |path, text| ours?(text) && !wanted.key?(path) }.keys
        FileUtils.mkdir_p("#{folder}/#{FOLDER}") if changed.any?
        changed.each { |path, text| File.binwrite("#{folder}/#{path}", text) }
        removed.each { |path| File.delete("#{folder}/#{path}") }

        updated, created = changed.keys.partition { |path| found.key?(path) }
        Written.new(created:, updated:, removed:)
      end

      def self.ours?(text) = text.start_with?(MARK)
      private_class_method :ours?

      def self.check_ours(path, text)
        return if text.nil? || ours?(text)

        Internal.misdeclared "#{path} isn't a file that Pinky wrote, and Pinky writes one there",
                             "move it to sig/, or remove it."
      end
      private_class_method :check_ours
    end
  end
end

require_relative "signatures/module_text"
