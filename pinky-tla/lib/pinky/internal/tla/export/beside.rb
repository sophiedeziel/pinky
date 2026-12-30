# frozen_string_literal: true

require "fileutils"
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

          # The values of that spec, as the lines of its .cfg.
          def values(name)
            file = @files.fetch(name).sub(/tla\z/, "cfg")
            path = File.expand_path(file, @app)
            raise NoAnswer.new("There is no #{file}, and #{@files.fetch(name)} needs it to be used.", "write that file, with the values to try.") unless File.file?(path)

            File.readlines(path, chomp: true, encoding: "UTF-8")
          end

          # The specs called `names`, as the block reads each file. `more` are texts by their module's name, which take the place of a
          # file. What goes wrong names the app's files.
          def read(names, more = {})
            Dir.mktmpdir("pinky-beside") do |all|
              @files.except(*more.keys).each { |name, file| FileUtils.cp(File.expand_path(file, @app), File.join(all, "#{name}.tla")) }
              more.each { |name, text| File.write(File.join(all, "#{name}.tla"), text) }
              names.to_h { |name| [name, yield(File.join(all, "#{name}.tla"))] }
            rescue NoAnswer => e
              problem, next_step = e.message.split("\nNext: ", 2)
              raise NoAnswer.new(theirs(problem.to_s, all), theirs(next_step.to_s, all))
            end
          end

          private

          def theirs(text, all) = text.gsub(%r{#{Regexp.escape(all)}/(\w+)\.tla}) { @files.fetch(Regexp.last_match(1).to_s, "#{Regexp.last_match(1)}.tla") }
        end
      end
    end
  end
end
