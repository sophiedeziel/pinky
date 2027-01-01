# frozen_string_literal: true

require "tmpdir"

module Pinky
  module Internal
    module TLA
      class Export
        # The specs that are there already: in the folder that is written to, or else in the app's own. SANY and TLC take every
        # module from one folder, so they are read together in one that is made for it.
        class Beside
          # `folders` are the app's names for them, the one that counts first in front. `app` is where they are.
          def initialize(folders, app:)
            @files = folders.uniq.reverse.flat_map do |folder|
              Dir.glob("*.tla", base: File.expand_path(folder, app)).map { |file| [File.basename(file, ".tla"), File.join(folder, file)] }
            end.to_h
            @app = app
          end

          # The file of a module's spec, by the app's name for it, or nil.
          def file(name) = @files[name]

          # What the .cfg of that spec says.
          def values(name)
            file = @files.fetch(name).sub(/tla\z/, "cfg")
            path = File.expand_path(file, @app)
            raise NoAnswer.new("There is no #{file}, and #{@files.fetch(name)} needs it to be used.", "write that file, with the values to try.") unless File.file?(path)

            Settings.new(file, text(file))
          end

          # The specs called `names`, as the block reads each file. `more` are texts by their module's name, which take the place of a
          # file. What goes wrong names the app's files.
          def read(names, more = {})
            Dir.mktmpdir("pinky-beside") do |all|
              @files.except(*more.keys).each { |name, file| File.write(File.join(all, "#{name}.tla"), text(file)) }
              more.each { |name, text| File.write(File.join(all, "#{name}.tla"), text) }
              names.to_h { |name| [name, yield(File.join(all, "#{name}.tla"))] }
            rescue NoAnswer => e
              problem, next_step = e.message.split("\nNext: ", 2)
              raise NoAnswer.new(theirs(problem.to_s, all), theirs(next_step.to_s, all))
            end
          end

          # The files of the specs there that a text names.
          def named(text) = @files.values.select { |file| text.match?(/#{Regexp.escape(file)}(?![\w.])/) }

          # The file that has a module's name but for its case, or nil.
          def misnamed(name) = @files.find { |one, _| one != name && one.casecmp?(name) }&.last

          private

          def text(file)
            File.read(File.expand_path(file, @app), encoding: "UTF-8").tap { |text| raise NoAnswer.new("#{file} isn't text in UTF-8.", "save it as UTF-8.") unless text.valid_encoding? }
          rescue SystemCallError => e
            raise NoAnswer.new("Pinky can't read #{file}: #{e.message[/\A[^@]+/].to_s.strip}.", "make it a file that can be read, or take it away.")
          end

          def theirs(text, all) = text.gsub(%r{#{Regexp.escape(all)}/(\w+)\.tla}) { @files.fetch(Regexp.last_match(1).to_s, "#{Regexp.last_match(1)}.tla") }
        end
      end
    end
  end
end
