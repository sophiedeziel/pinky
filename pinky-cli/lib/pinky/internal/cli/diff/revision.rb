# frozen_string_literal: true

require "open3"

module Pinky
  module Internal
    module CLI
      module Diff
        # A commit that Git knows by the name a person gave, and the files in it. It only asks Git: nothing is fetched, checked
        # out or written.
        class Revision
          # Without the first, Git fetches a file that a partial clone left out. The second keeps it from taking locks.
          ENVIRONMENT = { "GIT_NO_LAZY_FETCH" => "1", "GIT_OPTIONAL_LOCKS" => "0", "LC_ALL" => "C" }.freeze
          # What a person or CI sets for Git, such as safe.directory. Git passes these on to a submodule too.
          SETTINGS = %w[GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT].freeze
          FILES = %w[100644 100755].freeze
          private_constant :ENVIRONMENT, :SETTINGS, :FILES

          attr_reader :commit

          # `folder` is the app's, which may be anywhere in its repository. `base` never starts with -.
          def initialize(folder, base)
            @folder = folder
            @base = base
            @environment = ENVIRONMENT
            @environment = found_from_the_folder
            check_repository
            @commit = resolve
          end

          def to_s = Diff.named(@base, @commit)

          # The texts of the .json files in this folder of the app, by their paths from the app. Nil for what is no file, such
          # as a link. One in place of the folder is listed by the folder's own path.
          def texts(inside)
            listed = ask("ls-tree", "-r", "-z", @commit, "--", inside).split("\0").map { |line| line.split(/[ \t]/, 4) }
            listed.select { |_, _, _, path| path == inside || path.to_s.end_with?(".json") }
                  .to_h { |mode, _, object, path| [path.to_s, (ask("cat-file", "blob", object.to_s) if FILES.include?(mode))] }
          end

          # The last commit that this one and the current one have in common, or nil when this one is it: then nothing here is
          # older than what is compared with. False when Git finds none.
          def shared
            here, found = git("rev-parse", "--verify", "--quiet", "HEAD^{commit}")
            return unless found

            common, found = git("merge-base", @commit, here.strip)
            return false unless found

            common.strip unless common.strip == @commit
          end

          private

          # Git runs a hook with GIT_DIR and the like set, and then takes the folder it is in for the top of the repository: it
          # read the contracts of another app, that were there. Without them, it finds the repository from the app's folder.
          def found_from_the_folder
            names, = git("rev-parse", "--local-env-vars")
            { **(names.split("\n") - SETTINGS).to_h { |name| [name, nil] }, **ENVIRONMENT }
          end

          def check_repository
            _, found, said = git("rev-parse", "--git-dir")
            return if found

            raise Failure.new("Git finds no repository here: #{said.strip.delete_prefix("fatal: ")}", "run this in the folder of an app that is in a Git repository. If this one is, do what Git says.#{" GIT_DIR isn't used here: the repository has to be around the app." if ENV["GIT_DIR"]}")
          end

          def resolve
            found, fine = git("rev-parse", "--verify", "--quiet", "#{@base}^{commit}")
            # ^main and the like name what to leave out, and no commit.
            return found.strip if fine && found.strip.match?(/\A\h{40,}\z/)

            kind, known = git("cat-file", "-t", @base)
            raise Failure.new("#{@base} is a #{kind.strip} in this repository, and no commit.", "give a commit, a branch or a tag, such as pnk diff main.") if known

            shallow, = git("rev-parse", "--is-shallow-repository")
            if shallow.strip == "true"
              raise Failure.new("Git knows no commit #{@base} here, and this clone doesn't have the whole history.",
                                "fetch it, for example with git fetch --unshallow, or have CI check out the whole history. Then run this again.")
            end
            raise Failure.new("Git knows no commit #{@base} here.", "give a commit, a branch or a tag that git log shows. For a branch that only the remote has, write origin/ before its name.")
          end

          # What Git answers, or a Failure with its own words.
          def ask(*arguments)
            answer, found, said = git(*arguments)
            return answer if found

            raise Failure.new("Git can't read #{self}: #{first(said)}", "make sure that this clone has the whole of that commit, then run this again.")
          end

          def git(*arguments)
            # escape: a variable that is nil is taken out of the environment, which RBS doesn't have for Open3.
            answer, said, status = Open3.capture3((_ = @environment), *["git", "-C", @folder, *arguments], binmode: true)
            [answer.force_encoding(Encoding::UTF_8), status.success? == true, said.force_encoding(Encoding::UTF_8).scrub]
          rescue Errno::ENOENT
            raise Failure.new("pnk diff needs Git, which isn't installed or isn't on the PATH.", "install Git, then run this again.")
          end

          def first(said) = said.lines.first.to_s.chomp.delete_prefix("fatal: ")
        end
      end
    end
  end
end
