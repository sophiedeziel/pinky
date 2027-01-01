# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # The exact build of Pinky that runs: the Git revision of its checkout. A saved result of pnk spec counts only for the same one
      # (RFC 0016, "Checking a spec"). The revision is established from the files themselves, never from what a gem says of itself:
      # a gem from RubyGems, a checkout with a local change, and a gem built from a revision with a patch have none (#180).
      module Build
        # The libraries whose files decide what a check says.
        LIBRARIES = %w[pinky-core pinky-cli pinky-tla].freeze
        # The checkout that this file is in, if it is one.
        ROOT = File.expand_path("../../../../..", __dir__.to_s)
        # The first file of each library, which Ruby loads by this name.
        FIRST = { "pinky-core" => "pinky.rb", "pinky-cli" => "pinky-cli.rb", "pinky-tla" => "pinky-tla.rb" }.freeze
        # What Git reads from the environment can make it look at another repository, or at another index.
        UNSET = %w[GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_NAMESPACE].freeze
        PATIENCE = 30
        private_constant :FIRST, :UNSET, :PATIENCE

        # The revision, or nil. Every library that is loaded has to come from the checkout at `root`, and nothing in their folders may
        # differ from that commit: no change, no file that Git doesn't track, and none that it ignores.
        def self.revision(root: ROOT, loaded: $LOADED_FEATURES)
          return unless same_checkout?(root, loaded)

          top = git(root, "rev-parse", "--show-toplevel")&.strip
          return unless top && File.identical?(top, root)
          return unless git(root, "status", "--porcelain", "-z", "--untracked-files=all", "--ignored", "--", *LIBRARIES) == ""

          git(root, "rev-parse", "--verify", "HEAD^{commit}")&.strip&.then { |commit| commit if commit.match?(/\A\h{40,64}\z/) }
        end

        # pinky-core and pinky-tla always run. pinky-cli runs when pnk does.
        def self.same_checkout?(root, loaded)
          files = loaded.map(&:to_s)
          FIRST.all? do |library, first|
            found = files.select { |file| File.basename(file) == first && File.basename(File.dirname(file)) == "lib" }
            next library == "pinky-cli" if found.empty?

            found.all? { |file| File.identical?(File.dirname(file), File.join(root, library, "lib")) }
          end
        end

        # What Git wrote, or nil when it failed.
        def self.git(root, *arguments)
          environment = UNSET.to_h { |name| [name, nil] }
          done = Command.run("git", "-C", root, *arguments, timeout: PATIENCE, environment:)
          done.out if done.status.success?
        rescue Command::TookTooLong, SystemCallError
          nil
        end
        private_class_method :same_checkout?, :git
      end
    end
  end
end
