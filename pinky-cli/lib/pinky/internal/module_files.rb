# frozen_string_literal: true

require "fileutils"
require "securerandom"

module Pinky
  module Internal
    # The files that Pinky writes in one folder of an app, one per module: its signatures (RFC 0010) or its contracts (RFC
    # 0022). Paths are from the app's folder. Whoever uses it says which files there are Pinky's.
    class ModuleFiles
      # What a run did, as paths from the app's folder.
      Written = Data.define(:created, :updated, :removed) do
        # @implements Written

        def changed? = [created, updated, removed].any?(&:any?)

        # Whether a file that was read before this run may have shown an old picture of the app. A missing one hid nothing.
        def stale? = updated.any? || removed.any?
      end

      # What stopped a run that had changed some files already, which it names: the next run finds nothing wrong with those. It
      # also names the texts beside their places that it couldn't remove (`left`), since no later run does.
      class Unfinished < StandardError
        def initialize(error, done, left)
          said = [error.message.delete_suffix(".")]
          said << "Before that, this run changed #{done.join(", ")}" if done.any?
          said << "This run couldn't remove #{left.join(" and ")}: remove #{left.one? ? "it" : "them"} by hand" if left.any?
          super(said.join(". "))
        end
      end

      # `inside` is the folder in the app, and `extension` what its files end with.
      def initialize(app, inside, extension)
        @app = app
        @inside = inside
        @extension = extension
      end

      # The file of the module with this name. Only an app that doesn't use load_app has a nested module, whose file is in a
      # folder of its own.
      def path(name) = "#{@inside}/#{name.split("::").map { |one| Names.snake(one) }.join("/")}#{@extension}"

      # The files there are, with this extension.
      def all = Dir.glob("#{@inside}/**/*#{@extension}", base: @app).sort

      # What is a link in the folder, or the folder itself: `all` doesn't look behind one.
      def links = [@inside, *Dir.glob("#{@inside}/**/*", File::FNM_DOTMATCH, base: @app)].select { |path| File.symlink?(full(path)) }.sort

      # The folders whose files can't be listed or read, this one included: `all` passes over them without a word. One that this
      # one is in only has to be opened, since nothing in it is listed (chirp, on #377).
      def closed
        outside = above(@inside)[0...-1].to_a.select { |path| File.directory?(full(path)) && !File.executable?(full(path)) }
        outside + [@inside, *Dir.glob("#{@inside}/**/*/", base: @app)].map { |path| path.delete_suffix("/") }.uniq.select { |path| closed?(full(path)) }
      end

      def full(path) = "#{@app}/#{path}"
      def read(path) = File.binread(full(path))

      # Also a link that leads nowhere.
      def there?(path) = File.exist?(full(path)) || File.symlink?(full(path))

      # Pinky writes plain files, so a link is someone's own.
      def plain?(path) = File.file?(full(path)) && !File.symlink?(full(path))

      # Raises if two of the app's modules would have the same file.
      def check_names(modules)
        path, same = modules.group_by { |mod| path(mod.name.to_s) }.find { |_, found| found.size > 1 }
        Internal.misdeclared "#{same.map(&:name).join(" and ")} would have the same file, #{path}", "rename one of them." if same
      end

      # Raises if a folder can't be read, since a file of a module that is gone could stay in it (#351). Also if one on the way to
      # one of these files is a link. It leads to files that may be another app's, so nothing is written or removed through one.
      def check_folders(paths)
        shut = closed.first
        if shut
          Internal.misdeclared "The folder #{shut} can't be read, so what is in it can't be compared",
                               "give yourself the right to read it and to open it, for example with chmod u+rx, then run this again."
        end

        link = [@inside, *paths.map { |path| File.dirname(path) }].flat_map { |folder| above(folder) }.find { |folder| File.symlink?(full(folder)) }
        return unless link

        Internal.misdeclared "#{link} is a link, and Pinky writes and removes files only in the app's own folders", "put a folder there in place of the link."
      end

      # Writes these texts, by path, and removes `removed`. A file that hasn't changed isn't written again.
      def update(texts, removed: [])
        updated, created = texts.keys.partition { |path| File.exist?(full(path)) }
        updated.reject! { |path| read(path) == texts.fetch(path).b }
        replace(texts.slice(*created, *updated), removed)
        Written.new(created:, updated:, removed:)
      end

      private

      def closed?(folder) = File.directory?(folder) && !(File.readable?(folder) && File.executable?(folder))

      # `sig`, then `sig/pinky`, and so on.
      def above(folder) = folder.split("/").then { |parts| parts.each_index.map { |last| parts.take(last + 1).join("/") } }

      # Every text is written beside its place first, under a name that nobody reads, so what most often fails, such as a full
      # disk, fails before any file has changed. And a file is whole at every moment, also when the program is killed.
      def replace(texts, removed)
        # escape: an empty list doesn't say what it will hold.
        done = [] #: Array[String]
        # escape: the same.
        made = [] #: Array[String]
        beside = texts.to_h { |path, _| [path, "#{full(path)}.#{SecureRandom.hex(8)}.new"] }
        begin
          texts.each do |path, text|
            FileUtils.mkdir_p(File.dirname(full(path)))
            # Before it is written: half a text has to be removed too.
            made << beside.fetch(path)
            File.binwrite(beside.fetch(path), text)
          end
          beside.each { |path, file| File.rename(file, full(path)) and done << path }
          removed.each { |path| File.delete(full(path)) and done << "#{path} (removed)" }
        rescue SystemCallError => e
          left = made.reject { |file| remove(file) }.map { |file| file.delete_prefix("#{@app}/") }
          raise done.empty? && left.empty? ? e : Unfinished.new(e, done, left)
        ensure
          # Also when the program is stopped.
          made.each { |file| remove(file) }
        end
      end

      # Whether the file is gone.
      def remove(file)
        File.delete(file)
        true
      rescue Errno::ENOENT
        true
      rescue SystemCallError
        false
      end
    end
  end
end
