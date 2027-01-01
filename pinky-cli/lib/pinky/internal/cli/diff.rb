# frozen_string_literal: true

require "digest"

module Pinky
  module Internal
    module CLI
      # `pnk diff BASE`: what changed in the app's contracts since another commit (RFC 0008, "Comparing two contracts"). It
      # reads contracts/ as it is on disk, and the same folder in that commit. It neither loads the app nor writes anything.
      # With `--ratchet`, what goes backwards decides the exit code, and what breaks a caller doesn't (RFC 0016, "The ratchet").
      module Diff
        # What was found, apart from the words. `base` is what the person wrote, and `commit` the commit that it names.
        # `shared` is the last commit that it and this one have in common, when `base` has more since then: what it gained
        # reads as gone here. It is nil when nothing is to be said, and false when there is none. `ratchet` is what
        # `--ratchet` found, or nil without it.
        Compared = Data.define(:base, :commit, :shared, :changes, :ratchet) do
          # @implements Compared

          def initialize(base:, commit:, shared:, changes:, ratchet: nil) = super

          def of(*kinds) = changes.select { |change| kinds.include?(change.kind) }

          def code
            judged = ratchet
            return judged.code if judged

            of(:breaking, :weakening).any? ? FOUND : DONE
          end
        end

        USAGE = "write pnk diff and a commit, such as pnk diff main, and --ratchet to judge what goes backwards."
        HERE = "contracts/ in this folder"
        RATCHET = "--ratchet"
        private_constant :USAGE, :HERE, :RATCHET

        # Returns the exit code.
        def self.run(arguments)
          asked = Document.asked(arguments)
          return Document.print("diff") { Report.new(compare(read(asked))).to_h } if asked

          compared = compare(read(arguments))
          puts Report.new(compared).to_s
          compared.code
        end

        # A commit as the person wrote it, with the start of its own name.
        def self.named(base, commit) = commit.start_with?(base) ? commit[0, 7].to_s : "#{base} (#{commit[0, 7]})"

        # The commit to compare with, and whether to judge with the ratchet. A commit that starts with - would be an option to Git.
        def self.read(arguments)
          raise Failure.new("pnk diff takes #{RATCHET} once.", USAGE) if arguments.count(RATCHET) > 1

          base, *more = arguments - [RATCHET]
          raise Failure.new("pnk diff takes one commit to compare with.", USAGE) if base.nil? || more.any? || base.empty? || base.start_with?("-")

          [base, arguments.include?(RATCHET)]
        end
        private_class_method :read

        # `asked` is what `read` gives.
        def self.compare(asked)
          base, ratchet = asked
          App.entry
          files = Contract::Files.new(App.folder)
          revision = Revision.new(App.folder, base)
          refuse_closed(files.closed)
          refuse_left_out(revision.left_out(Contract::Files::FOLDER))
          now = contracts(HERE, files.links, "put the files there in place of the link, then run this again.") { files.check([]) }
          if now.empty?
            raise Failure.new("There is no contract in contracts/ in this folder, so there is nothing to compare.", "run pnk check, which writes them when it passes.")
          end

          was = contracts("contracts/ in #{revision}", revision.links(Contract::Files::FOLDER), "compare with another commit. To compare with this one, check it out on a branch of its own. There, run git rm -r contracts, then pnk check " \
                                                        "with this version of Pinky, then git add contracts and git commit. Give pnk diff that branch.", always: true) { files.read(revision.texts(Contract::Files::FOLDER)) }
          if was.empty?
            raise Failure.new("There is no contract in #{revision}, so there is nothing to compare with.",
                              "if this app has just started with contracts, commit contracts/. The comparison works from that commit on. Else give a commit that has them.")
          end

          changes = Contract::Comparison.of_app(was, now)
          judged = judge(files, revision, was, now, changes) if ratchet
          Compared.new(base:, commit: revision.commit, shared: revision.shared, changes:, ratchet: judged)
        end
        private_class_method :compare

        # RFC 0016, "The ratchet". The entries that count are those of `pinky.yml` as it is: in a change that isn't a defining
        # one, it is the base commit's, or the change is refused.
        def self.judge(files, revision, was, now, changes)
          shared = revision.shared
          unless shared.nil?
            raise Failure.new("#{revision} has commits that the current one doesn't have, so what they added would read as gone here.",
                              shared ? "merge #{revision} into this branch first, then run pnk check and this again." : "fetch the whole history, for example with git fetch --unshallow, then run this again.")
          end

          unseen, next_step = revision.unseen(Settings::FILE)
          if unseen && next_step
            raise Failure.new("#{Settings::FILE} is in this folder, and #{unseen}. So Git doesn't show a change to it, yet its entries under ratchet: would count here.", next_step)
          end

          refuse_hidden(revision.hidden)
          names = (was.keys | now.keys).sort
          based = begin
            Settings.ratchet_of(revision.text(Settings::FILE) || "", names)
          rescue Failure => e
            problem, = Check.told(e, "")
            raise Failure.new("#{problem.delete_suffix(".")}. That is in #{Settings::FILE} of #{revision}.", "compare with a commit whose #{Settings::FILE} this version of Pinky reads.")
          end
          Ratchet::Judged.new(was:, now:, changes:, written: Settings.ratchet_in(App.folder, names), based:, base: revision.to_s, changed: revision.changed,
                              uncommitted: revision.uncommitted(Contract::Files::FOLDER), paths: names.to_h { |name| [name, files.path(name)] }, specs: specs(now))
        end
        private_class_method :judge

        # Each module's spec as it is on disk, for those that have one there or in their contract (RFC 0016).
        def self.specs(now)
          found = now.to_h do |name, contract|
            path = contract.spec&.path || File.join(Check::Conformance::FOLDER, "#{name.gsub("::", "_")}.tla")
            exists = File.file?(File.join(App.folder, path))
            files = contract.spec&.files.to_a.to_h do |file|
              at = File.join(App.folder, File.dirname(path), file.name)
              [file.name, (Digest::SHA256.file(at).hexdigest if File.file?(at))]
            end
            [name, Ratchet::Judged::OnDisk.new(path:, exists:, files:, saved: nil)]
          end.select { |name, disk| disk.exists || now.fetch(name).spec }
          return found if found.none? { |_, disk| disk.exists }

          saved = saved_of(found.values.select(&:exists).map(&:path))
          found.transform_values { |disk| disk.with(saved: saved[disk.path]) }
        end
        private_class_method :specs

        # What pnk spec saved for each of these specs, or an Unread for each when pinky-tla isn't in the bundle.
        def self.saved_of(paths)
          begin
            require "pinky-tla"
          rescue LoadError => e
            raise unless e.path == "pinky-tla"

            missing = Ratchet::Judged::Unread.new(problem: "pnk diff --ratchet reads what pnk spec saved only with the gem pinky-tla, which isn't in this app's bundle",
                                                  next_step: 'add gem "pinky-tla", group: :development, require: false to the Gemfile, in the git block that has pinky-cli, then run bundle install')
            return paths.to_h { |path| [path, missing] }
          end
          Dir.chdir(App.folder) { paths.to_h { |path| [path, TLA::Saved.of(path)] } }
        end
        private_class_method :saved_of

        # A file whose change Git doesn't show could be code, or what is checked, that no side of the change names.
        def self.refuse_hidden(found)
          return if found.empty?

          paths = found.map(&:first)
          raise Failure.new("Git is told to take #{paths.first(3).join(", ")}#{" and #{paths.size - 3} more" if paths.size > 3} as unchanged (#{found.map(&:last).uniq.join(", ")}). " \
                            "So a change to #{paths.one? ? "it" : "them"} isn't seen, and the ratchet would judge another change than the one here.",
                            "run #{Revision.unflag(found)}, then run this again.")
        end
        private_class_method :refuse_hidden

        # What is in such a folder would read as gone, or not at all (printfarm, on #322).
        def self.refuse_closed(folders)
          return if folders.empty?

          raise Failure.new("The folder #{folders.first} can't be read, so what is in it can't be compared.", "give yourself the right to read it and to open it, for example with chmod u+rx, then run this again.")
        end
        private_class_method :refuse_closed

        # A contract that isn't on disk would read as gone.
        def self.refuse_left_out(paths)
          return if paths.empty?

          raise Failure.new("A sparse checkout leaves #{paths.join(", ")} out of this folder, so what is in it can't be compared.",
                            "take contracts/ into the checkout, or all of it with git sparse-checkout disable, then run this again.")
        end
        private_class_method :refuse_left_out

        # The contracts of one side, by the name of their module. A file that can't be read is never "no difference", and nor
        # is one behind a link. `next_step` is what to do about a link, and with `always` about any of them: what a message of
        # the files says goes for those on disk only.
        def self.contracts(side, links, next_step, always: false)
          if links.any?
            raise Failure.new("#{links.first} is a link or another repository, and what is behind it isn't read. That is in #{side}.", next_step)
          end

          yield.to_h { |name, text| [name, Contract.read(text, name)] }
        rescue ArgumentError, Contract::Unreadable, SystemCallError => e
          problem, own = Check.told(e, "correct that, then run this again.")
          raise Failure.new("#{problem.delete_suffix(".")}. That is in #{side}.", always ? next_step : own)
        end
        private_class_method :contracts
      end
    end
  end
end

require_relative "diff/revision"
require_relative "diff/report"
