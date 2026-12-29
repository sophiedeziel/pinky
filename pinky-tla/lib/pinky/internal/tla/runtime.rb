# frozen_string_literal: true

require "fileutils"

module Pinky
  module Internal
    module TLA
      # The Java that Pinky fetches when there is none: one pinned version of Eclipse Temurin, for each kind of machine,
      # in a folder of its own. Nothing is installed (RFC 0016, "Java, for the checks only").
      module Runtime
        RELEASE = "21.0.13.1+2"
        FROM = "https://github.com/adoptium/temurin21-binaries/releases/download/jdk-21.0.13.1%2B2/OpenJDK21U-jre_"

        def self.download(machine, size, sha256) = Download.new(url: "#{FROM}#{machine}_hotspot_21.0.13.1_2.tar.gz", size:, sha256:)
        private_class_method :download

        # The fingerprints are those that Adoptium publishes for this release: api.adoptium.net/v3/assets, and the
        # .sha256.txt beside each file.
        DOWNLOADS = {
          "aarch64-mac" => download("aarch64_mac", 47_946_379, "848feb1906c7de79de4f8391636042193fbd46eff86e26299506c4656f62c260"),
          "x64-mac" => download("x64_mac", 41_907_486, "10cee6ba4cd83fd4613a3f0bb3ef9dddd68c68d5f3ccfcc7e456707c9e1eafe0"),
          "aarch64-linux" => download("aarch64_linux", 51_283_573, "52bc58323d9266538a6361a3cf8365fc1186dd9510d7f33f623681c4aabb7e72"),
          "x64-linux" => download("x64_linux", 52_190_567, "18f44fab9065217f3ba61d0eef8a7b5f3c3713aa7293001b0d4ac10ede3850f0"),
          "aarch64-linux-musl" => download("aarch64_alpine-linux", 51_326_014, "0236751150c82f1ef91be8cc32a36091a95e97650285fea848f2bb82311e5da7"),
          "x64-linux-musl" => download("x64_alpine-linux", 52_334_950, "72835f41a468ae949fc058f8ec6a73d303ca3e5ea165621e08aacb36bb537bba")
        }.freeze

        # The program of the Java that was fetched into `folder`, in a list, or an empty one.
        def self.fetched(folder: self.folder) = Dir.glob("{Contents/Home/,}bin/java", base: folder).map { |java| File.join(folder, java) }

        # Fetches the pinned Java into `folder`, and returns it. One that is there already and works is kept. `fetch` writes
        # a Download to a path once it is checked.
        def self.fetch(folder: self.folder, machine: self.machine, fetch: ->(download, path) { download.to(path) })
          there = working(folder)
          return there if there

          download = DOWNLOADS.fetch(machine) do
            raise NoAnswer.new("Pinky has no Java to fetch for this machine (#{machine}).", "#{Java::INSTALL}.")
          end
          one_at_a_time(File.dirname(folder)) do |beside|
            next if working(folder) # Another fetch ended in the meantime.

            # Beside the folder, so that it takes its place in one move: a fetch that was stopped is never found.
            Dir.mktmpdir("fetching-", beside) do |fresh|
              unpacked = unpack(download, fresh, fetch)
              FileUtils.rm_rf(folder)
              File.rename(unpacked, folder)
            end
          end
          working(folder) or raise NoAnswer.new("The Java that was fetched into #{folder} doesn't work here.", "remove that folder, and #{Java::INSTALL}.")
        rescue SystemCallError => e
          raise NoAnswer.new("Java couldn't be kept in #{folder}: #{e.message}.", "correct that, then try again, or #{Java::INSTALL}.")
        end

        # Where the cache of the person who runs the check is: a machine needs one, whatever its number of apps.
        def self.folder(env: ENV)
          cache = env.fetch("XDG_CACHE_HOME", "")
          cache = File.join(Dir.home, ".cache") unless File.absolute_path?(cache)
          File.join(cache, "pinky", "java-#{RELEASE}")
        end

        # This machine, as in DOWNLOADS.
        def self.machine(platform = RUBY_PLATFORM)
          processor = platform.match?(/\A(arm64|aarch64)/) ? "aarch64" : platform[/\A[^-]+/].to_s.sub(/\A(x86_64|x64)\z/, "x64")
          system = platform.include?("darwin") ? "mac" : platform[/linux(-musl)?/] || platform
          "#{processor}-#{system}"
        end

        # The system lets go of the lock when a process ends, also a killed one. So whatever another fetch left here is of no
        # use to anyone, and goes.
        def self.one_at_a_time(folder)
          FileUtils.mkdir_p(folder)
          File.open(File.join(folder, "fetching.lock"), File::RDWR | File::CREAT) do |lock|
            lock.flock(File::LOCK_EX)
            FileUtils.rm_rf(Dir.glob("fetching-*", base: folder).map { |left| File.join(folder, left) })
            yield folder
          end
        end

        # What the archive holds is one folder, with Java in it.
        def self.unpack(download, fresh, fetch)
          archive = File.join(fresh, "java.tar.gz")
          fetch.call(download, archive)
          unpacked = File.join(fresh, "unpacked")
          Dir.mkdir(unpacked)
          done = Command.run("tar", "-xzf", archive, "-C", unpacked, timeout: 600)
          inside = Dir.children(unpacked)
          return File.join(unpacked, inside.fetch(0)) if done.status.success? && inside.size == 1

          raise NoAnswer.new("The Java that was fetched couldn't be unpacked: #{done.err.scrub.strip}.", "check that the disk isn't full, then try again.")
        rescue Command::TookTooLong
          raise NoAnswer.new("Unpacking the Java that was fetched took too long, so it was stopped.", "try again when the machine is less busy.")
        end

        def self.working(folder)
          fetched(folder:).each do |program|
            java = Java.try(program)
            return java if java.is_a?(Java)
          end
          nil
        end
        private_class_method :one_at_a_time, :unpack, :working
      end
    end
  end
end
