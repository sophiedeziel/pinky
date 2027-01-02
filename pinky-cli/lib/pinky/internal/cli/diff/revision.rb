# frozen_string_literal: true

require "open3"
require "pathname"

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

          # The texts of the .json files in this folder of the app, by their paths from the app.
          def texts(inside)
            listed(inside).select { |mode, _, path| FILES.include?(mode) && path.end_with?(".json") }.to_h { |_, object, path| [path, ask("cat-file", "blob", object)] }
          end

          # The text of one file of the app in it, or nil when it has no such plain file.
          def text(path)
            found = listed(path).find { |mode, _, at| at == path && FILES.include?(mode) }
            ask("cat-file", "blob", found[1]).force_encoding(Encoding::UTF_8) if found
          end

          # The files of the repository that differ from it, committed or not, and the new ones that Git doesn't ignore, by their
          # paths from the app. A file that was renamed is there by both names. One outside the app's folder starts with ../: it
          # can be code that the app loads, or the .github/ that runs its checks (#486).
          def changed
            differ = ask("diff", "--name-only", "--no-renames", "--no-ext-diff", "--no-textconv", "-z", @commit, "--", ":/").split("\0")
            added = ask("ls-files", "--others", "--exclude-standard", "--full-name", "-z", "--", ":/").split("\0")
            (differ + added).uniq.map { |path| from_app(path) }.sort
          end

          # Why Git doesn't show a change to this file of the app, and what to do, or nil when it does: a new file that Git ignores,
          # or one that it is told to take as unchanged (#486).
          def unseen(path)
            return unless File.exist?("#{@folder}/#{path}")

            tag = ask("ls-files", "-v", "-z", "--", path).split("\0").first
            if tag&.match?(/\A(S|[a-z]) /)
              flag = tag.start_with?("S ") ? "skip-worktree" : "assume-unchanged"
              return ["Git is told to take it as unchanged (#{flag})", "run #{Revision.unflag([[path, flag]])}, then run this again."]
            end
            return unless tag.nil? && !ask("ls-files", "--others", "--ignored", "--exclude-standard", "-z", "--", path).empty?

            source, line, pattern = ask("check-ignore", "-v", "--", path).split("\t").first.to_s.split(":", 3)
            ["Git ignores it (#{source.to_s.start_with?("/") ? source : from_app(source.to_s)}, line #{line}: #{pattern})",
             "take it out of what Git ignores, and commit it in a change of its own that a person approves. Or move it out of this folder. Then run this again."]
          end

          # The files of the repository that Git is told to take as unchanged, and that are on disk, by their paths from the app,
          # each with the flag: Git shows no change to them, so the change that is judged may not be the one on disk (storefront, on
          # #488). A sparse checkout's files aren't on disk.
          def hidden
            ask("ls-files", "-v", "-z", "--full-name", "--", ":/").split("\0").filter_map do |entry|
              tag, path = entry.split(" ", 2)
              next unless path && tag.to_s.match?(/\A(S|[a-z])\z/)

              at = from_app(path)
              [at, tag == "S" ? "skip-worktree" : "assume-unchanged"] if File.exist?("#{@folder}/#{at}")
            end
          end

          # The commands that take the flags of `hidden` off. Git applies one such option for each command.
          def self.unflag(found) = found.group_by(&:last).map { |flag, files| "git update-index --no-#{flag} #{files.map(&:first).join(" ")}" }.join(" and ")

          # The .json files of this folder that the current commit doesn't have as they are in the folder: changed, removed,
          # or not added, ignored or not.
          def uncommitted(inside)
            differ = ask("diff", "--name-only", "--no-renames", "--no-ext-diff", "--no-textconv", "-z", "--relative", "HEAD", "--", inside).split("\0")
            (differ + ask("ls-files", "--others", "-z", "--", inside).split("\0")).select { |path| path.end_with?(".json") }.uniq.sort
          end

          # What is no file in it: a link, whose target isn't in the listing, or another repository. One in place of the folder
          # is listed by the folder's own path.
          def links(inside) = listed(inside).filter_map { |mode, _, path| path unless FILES.include?(mode) }

          # The .json files of this folder that a sparse checkout leaves out here. One that a person removed isn't among them.
          def left_out(inside)
            entries = ask("ls-files", "-t", "-z", "--", inside).split("\0")
            entries.filter_map { |entry| entry.delete_prefix("S ") if entry.start_with?("S ") && entry.end_with?(".json") }.reject { |path| File.exist?("#{@folder}/#{path}") }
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

          # A path from the top of the repository, as a path from the app's folder.
          def from_app(path)
            inside = @inside ||= ask("rev-parse", "--show-prefix").chomp
            path.start_with?(inside) ? path.delete_prefix(inside) : "#{"../" * inside.count("/")}#{path}"
          end

          def listed(inside)
            ask("ls-tree", "-r", "-z", @commit, "--", inside).split("\0").map do |line|
              mode, _, object, path = line.split(/[ \t]/, 4)
              [mode.to_s, object.to_s, path.to_s]
            end
          end

          # Git runs a hook with GIT_DIR and the like set, and then takes the folder it is in for the top of the repository: it
          # read the contracts of another app, that were there. Without them, it finds the repository from the app's folder.
          def found_from_the_folder
            names, = git("rev-parse", "--local-env-vars")
            { **(names.split("\n") - SETTINGS).to_h { |name| [name, nil] }, **ENVIRONMENT }
          end

          def check_repository
            _, found, said = git("rev-parse", "--git-dir")
            return check_folder if found

            raise Failure.new("Git finds no repository here: #{said.strip.delete_prefix("fatal: ")}", "run this in the folder of an app that is in a Git repository. If this one is, do what Git says.#{" GIT_DIR isn't used here: the repository has to be around the app." if ENV["GIT_DIR"]}")
          end

          # With core.bare, or core.worktree somewhere else, Git takes another folder for the top of the repository too. The top
          # is where .git is, also in a worktree and in a submodule.
          def check_folder
            top, found = git("rev-parse", "--show-toplevel")
            around = Pathname.new(@folder).ascend.find { |folder| folder.join(".git").exist? }
            return if found && around && File.identical?(top.chomp, around.to_s)

            raise Failure.new("Git finds a repository around this folder, but doesn't take the folder for a part of it.",
                              "look at core.bare and core.worktree, which git config --show-origin --get-regexp 'core.(bare|worktree)' prints, and correct what is wrong. " \
                              "Or run this in another checkout.")
          end

          # No name of a branch or a tag has two dots. A path or a text to look for, after a colon or in braces, may.
          def refuse_range
            raise Failure.new("#{@base} is a range, and no commit.", "give one commit, a branch or a tag, such as pnk diff main. It is compared with the contracts in this folder.")
          end

          def resolve
            refuse_range if @base.gsub(/@?\{.*?\}/, "").split(":", 2).first.to_s.include?("..")

            # Git picks one of two things with the same name, and only warns. Asked for here, since a setting can turn that off.
            found, fine, said = git("-c", "core.warnAmbiguousRefs=true", "rev-parse", "--verify", "#{@base}^{commit}")
            refuse_two(said) if said.match?(/^warning: refname .* is ambiguous/m) && !@base.match?(/\A\h{40,}\z/)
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

          def refuse_two(said)
            name, rest = @base.split(/(?=[~^:]|@\{)/, 2)
            full = full_names(name.to_s)
            # What else has the name isn't always in a place that has it written so: on macOS, a branch called head is HEAD too.
            if full.size == 1
              raise Failure.new("#{name} may name more than one thing in this repository. Git says: #{said[/^warning: (refname .* is ambiguous)/, 1]}.",
                                "write the one you mean in full, such as pnk diff #{full.first}#{rest}, which is the one that Git takes.")
            end
            raise Failure.new("#{name} names more than one thing in this repository: #{full.join(", ")}.", "write the one you mean in full, such as pnk diff #{full.first}#{rest}.")
          end

          # Where Git looks for a name (gitrevisions), then the commits whose own name starts like that.
          def full_names(name)
            places = ["refs/heads/#{name}", "refs/tags/#{name}", "refs/remotes/#{name}", "refs/remotes/#{name}/HEAD", "refs/#{name}"]
            found = places & git("for-each-ref", "--format=%(refname)", *places).fetch(0).to_s.split("\n")
            if name.match?(/\A\h{4,}\z/)
              objects, = git("rev-parse", "--disambiguate=#{name}")
              found += objects.split("\n").select { |object| git("cat-file", "-t", object).fetch(0).to_s.strip == "commit" }
            end
            # A branch called HEAD, or the like: what Git picks is in no such place.
            found.size > 1 ? found : [*found, git("rev-parse", "--verify", "--quiet", "#{name}^{commit}").fetch(0).to_s.strip]
          end

          # What Git answers, or a Failure with its own words.
          def ask(*arguments)
            answer, found, said = git(*arguments)
            return answer if found

            raise Failure.new("Git can't read #{self}: #{first(said)}", "fetch what this clone doesn't have of it, for example with git fetch --refetch --no-filter, then run this again.")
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
