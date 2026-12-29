# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # A Java that can run TLC: its program, and its version.
      Java = Data.define(:program, :version) do
        # @implements Java

        # The first Java that works and is new enough: the one JAVA_HOME names, then those on the PATH, then the one that
        # Pinky fetched. Raises NoAnswer, with what is wrong with each, when there is none.
        def self.find(env: ENV, fetched: Runtime.fetched)
          home = env.fetch("JAVA_HOME", "")
          refused = candidates(env, home, fetched).map do |program|
            java = try(program)
            return java if java.is_a?(Java)

            "\n  #{program}: #{java}"
          end
          refused.unshift("\n  JAVA_HOME is #{home}, #{unusable(home)}") unless home.empty?
          raise NoAnswer.new("TLC needs Java #{Java::OLDEST} or later, and there is none here#{":" if refused.any?}#{refused.join}",
                             "run pnk spec --fetch-java, which keeps one in a folder of its own, or #{Java::INSTALL}.")
        end

        # The Java at `program`, or why it can't be used.
        def self.try(program)
          done = Command.run(program, "-XshowSettings:properties", "-version", timeout: Java::PATIENCE)
          # Before Java 9, version 8 was called 1.8.
          version = done.err.scrub[/^\s*java\.specification\.version = (?:1\.)?(\d+)/, 1]
          # On macOS, /usr/bin/java is there without any Java. It says so, and fails.
          return "it isn't a working Java#{" (#{done.err.scrub.lines.first&.strip})" unless done.err.strip.empty?}" unless done.status.success? && version
          return "it is Java #{version}, which is too old" if version.to_i < Java::OLDEST

          new(program:, version: version.to_i)
        rescue Command::TookTooLong
          "it didn't say its version within #{Java::PATIENCE} seconds"
        rescue SystemCallError => e
          "it can't be started (#{e.message})"
        end

        # A folder of the PATH that isn't a full path, such as ".", depends on where the check runs, so it is left out.
        def self.candidates(env, home, fetched)
          folders = env.fetch("PATH", "").split(File::PATH_SEPARATOR).select { |folder| File.absolute_path?(folder) }
          folders.unshift(File.join(home, "bin")) if File.absolute_path?(home)
          [*folders.map { |folder| File.join(folder, "java") }, *fetched].uniq.select { |file| File.file?(file) && File.executable?(file) }
        end

        def self.unusable(home)
          return "which isn't a full path" unless File.absolute_path?(home)

          File.file?(File.join(home, "bin", "java")) ? "whose bin/java can't be used" : "which has no bin/java"
        end
        private_class_method :candidates, :unusable
      end

      class Java
        # RFC 0016: "TLC needs Java 11 or later".
        OLDEST = 11
        INSTALL = "install Java #{OLDEST} or later yourself, for example from https://adoptium.net"
        # In seconds. A machine that is busy can take several to start Java.
        PATIENCE = 60
      end
    end
  end
end
