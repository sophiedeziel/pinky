# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # `pnk diff BASE`: what changed in the app's contracts since another commit (RFC 0008, "Comparing two contracts"). It
      # reads contracts/ as it is on disk, and the same folder in that commit. It neither loads the app nor writes anything.
      module Diff
        # What was found, apart from the words. `base` is what the person wrote, and `commit` the commit that it names.
        # `shared` is the last commit that it and this one have in common, when `base` has more since then: what it gained
        # reads as gone here. It is nil when nothing is to be said, and false when there is none.
        Compared = Data.define(:base, :commit, :shared, :changes) do
          # @implements Compared

          def of(*kinds) = changes.select { |change| kinds.include?(change.kind) }
          def code = of(:breaking, :weakening).any? ? FOUND : DONE
        end

        USAGE = "write pnk diff and a commit, such as pnk diff main."
        HERE = "contracts/ in this folder"
        private_constant :USAGE, :HERE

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

        # The commit to compare with. One that starts with - would be an option to Git.
        def self.read(arguments)
          raise Failure.new("pnk diff --ratchet isn't built yet.", "run pnk diff without it, and read the report or the exit code.") if arguments.include?("--ratchet")

          base, *more = arguments
          raise Failure.new("pnk diff takes one commit to compare with.", USAGE) if base.nil? || more.any? || base.empty? || base.start_with?("-")

          base
        end
        private_class_method :read

        def self.compare(base)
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

          Compared.new(base:, commit: revision.commit, shared: revision.shared, changes: Contract::Comparison.of_app(was, now))
        end
        private_class_method :compare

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
