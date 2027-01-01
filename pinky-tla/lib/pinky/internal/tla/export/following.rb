# frozen_string_literal: true

require "pinky/internal/proof"

module Pinky
  module Internal
    module TLA
      class Export
        # What the prover found out about a piece of the app's code, as a tree: a Choice for each question that the code asks
        # of an unknown value, and at the end of each path what the code gives there, or Unfollowed.
        Choice = Data.define(:condition, :yes, :no)

        # The condition that the status of `owner` is one of these. The prover follows each status apart.
        InStatus = Data.define(:owner, :statuses)

        # The condition that two states have the same status.
        SameStatus = Data.define(:owner, :other)

        # Where the export can't say what the code does, and why. It is never left out: the spec has a NotFollowed there
        # (RFC 0016, "Exporting a slice").
        Unfollowed = Data.define(:where, :reason)

        # A known text, in a condition or as a value.
        Text = Data.define(:value)

        # Where Pinky writes the reader of a status.
        PINKY_READER = Aggregate.instance_method(:with).source_location&.first
        # The `note` of the walk that runs now, for the states that Pinky's machine makes in it.
        WALK = :"pinky export walk"
        # Where Pinky's machine is, which reaches the status through Machine#status_of and copies a state with Machine#put.
        MACHINE = "/pinky/internal/machine.rb"
        private_constant :PINKY_READER, :WALK, :MACHINE

        # What the code is given, with unknown values: a state of `kind`, in one of `statuses`, or an input.
        Subject = Data.define(:owner, :kind, :statuses) do
          # @implements Subject


          def self.state(owner, aggregate, statuses = Subject.statuses(aggregate)) = new(owner:, kind: aggregate, statuses:)
          def self.input(input) = new(owner: "input", kind: input, statuses: [nil])
          def self.statuses(aggregate) = aggregate.machine&.statuses.then { |all| all.nil? || all.empty? ? [nil] : all }

          # Why the code about this aggregate can't be followed, or nil. What reads the status past Pinky's reader can keep it
          # unseen: a reader that the app wrote (#439), another name of Pinky's, or a method that reads `@status` itself
          # (#450). Each read of the status would look new, and a kept one would answer for every combination. For the last
          # two, only code that calls one is not followed (#460): see `note`. Ruby calls initialize_copy and its kind itself,
          # on a copy that notes nothing yet, but an aggregate with its own is never followed (Proof.own_making).
          def self.own_reader(aggregate)
            name = aggregate.machine&.name or return
            file, line = aggregate.instance_method(name).source_location
            return if file == PINKY_READER

            Prover::NoTranslation.new(reason: "#{aggregate} has its own reader of #{name}, which Pinky can't tell from its machine's",
                                      next_step: "take it out: the machine gives #{aggregate} a reader of #{name}", location: file ? "#{file}:#{line}" : aggregate.name.to_s)
          end

          # The methods of the aggregate that read the status past Pinky's reader, by their names, each with what it does: it is
          # another name of the reader, or it reads `@status` itself.
          def self.past_readers(aggregate)
            # escape: an empty hash doesn't say what it will hold.
            found = {} #: Hash[Symbol, String]
            name = aggregate.machine&.name or return found
            (aggregate.instance_methods + aggregate.private_instance_methods).each do |known|
              method = aggregate.instance_method(known)
              if known != name && method.original_name == name
                found[known] = "is another name of #{name}"
              elsif Subject.reads?(method, name)
                found[known] = "reads @#{name} itself"
              end
            end
            found
          end

          # Whether this code reads the instance variable of the status by its name, as `@status`, in its own instructions or in
          # a block of them. Ruby shows them on CRuby alone: elsewhere, nothing is found.
          def self.reads?(code, name)
            return false unless defined?(RubyVM::InstructionSequence)

            variable = :"@#{name}"
            # escape: a Method, an UnboundMethod or a Proc, which Ruby's own signature of `of` lists apart.
            instructions = RubyVM::InstructionSequence.of(_ = code)&.to_a.to_a.flatten
            instructions.each_cons(2).any? { |instruction, operand| instruction == :getinstancevariable && operand == variable }
          end

          def fields = kind.fields
          # escape: Steep doesn't narrow a class by a comparison.
          def aggregate = kind < Aggregate ? (_ = kind) : nil

          # Whether these values are within their fields' limits. It asks as evolve does, so that the same question isn't new.
          def within?(values)
            fields.all? do |field|
              value = values.fetch(field.name)
              (field.min.nil? || value >= field.min) && (field.max.nil? || value <= field.max)
            end
          end

          # Made without its own `new`, which would ask whether each value is within its limits. A guard that asks the same
          # again would then look as if it asked nothing. `note` makes a state that notes each time the code reads its status.
          def make(values, status, note = nil)
            aggregate = self.aggregate
            if aggregate
              state = Proof.state(aggregate, values, status)
              return note ? note.call(aggregate, state) : state
            end

            input = kind.allocate
            values.each { |name, value| input.instance_variable_set(:"@#{name}", value) }
            input.freeze
          end

          # A copy of the state whose status, once read, calls `seen`, also through `instance_variable_get`. So does a copy made
          # with `with`, `dup` or `clone` (#450). A block that `instance_eval` or `instance_exec` runs with the state as self
          # can read `@status` past the reader, and so can a text that `instance_eval` runs: `past` is called then, with why.
          # So it is when the code calls one of `readers`, the aggregate's methods that read the status past its reader (#460).
          def self.noting(aggregate, state, seen, past, readers)
            aggregate.machine ? Subject.note(aggregate, state.dup, seen, past, readers).freeze : state
          end

          # Gives `copy` what `noting` says, and leaves it as it is otherwise: `dup` gives a copy that isn't frozen.
          def self.note(aggregate, copy, seen, past, readers)
            name = aggregate.machine&.name or return copy
            copy.define_singleton_method(name) do
              seen.call
              # escape: the aggregate's own reader, which Steep doesn't see from a block. Watch stops a walk that binds a method.
              super() # steep:ignore UnexpectedSuper
            end
            copy.define_singleton_method(:instance_variable_get) do |variable|
              seen.call if variable.to_s == "@#{name}"
              # escape: as for the reader.
              super(variable) # steep:ignore UnexpectedSuper
            end
            %i[instance_eval instance_exec].each do |method|
              copy.define_singleton_method(method) do |*arguments, &block|
                if (method == :instance_eval && arguments.first.is_a?(String)) || (block && Subject.reads?(block, name))
                  past.call("it runs code with a state as self, by #{method}, that reads its status past its reader")
                end
                # escape: as for the reader.
                super(*arguments, &block) # steep:ignore UnexpectedSuper
              end
            end
            # Its own read is the machine's: it reaches the status through Machine#status_of, from this file.
            copy.define_singleton_method(:with) do |**changes|
              # escape: as for the reader, and its copy is a state too.
              Subject.noting(aggregate, super(**changes), seen, past, readers) # steep:ignore UnexpectedSuper, FallbackAny
            end
            # Ruby's `dup` leaves out what is defined here. Pinky's machine uses it too, to put the status after an event: its copy
            # stays plain, as evolve refuses a state with methods of its own, and the machine keeps nothing.
            copy.define_singleton_method(:dup) do
              # escape: as for the reader.
              plain = super() # steep:ignore UnexpectedSuper
              caller_locations(1, 1).to_a.first&.path.to_s.end_with?(MACHINE) ? plain : Subject.note(aggregate, plain, seen, past, readers)
            end
            # Last, so that one of the methods above that the app wrote again is noted too. Each call goes through the copy: Watch
            # stops a walk that binds a method to it.
            (readers[aggregate] ||= Subject.past_readers(aggregate)).each do |method, how|
              copy.define_singleton_method(method) do |*arguments, **keywords, &block|
                past.call("it calls #{aggregate}##{method}, which #{how}, past the reader that Pinky follows")
                # escape: as for the reader.
                super(*arguments, **keywords, &block) # steep:ignore UnexpectedSuper, FallbackAny
              end
              # A protected one stays public: on the copy alone, another state couldn't call it. Each call ends the walk's answer.
              copy.singleton_class.__send__(:private, method) if aggregate.private_method_defined?(method)
            end
            copy
          end

          # Pinky's machine makes the state after each event anew, so it has no reader of its own. Within a walk, it gets one.
          def self.noting_events(aggregate)
            table = aggregate.evolve
            return if table.singleton_methods.include?(:apply)

            table.define_singleton_method(:apply) do |state, event|
              # escape: as for the reader.
              after = super(state, event) # steep:ignore UnexpectedSuper
              note = Thread.current[WALK]
              note && after ? note.call(aggregate, after) : after
            end
          end
        end

        # What a tree holds, and trees made from it.
        module Tree
          def self.leaves(tree) = tree.is_a?(Choice) ? leaves(tree.yes) + leaves(tree.no) : [tree]
          def self.conditions(tree) = tree.is_a?(Choice) ? [tree.condition, *conditions(tree.yes), *conditions(tree.no)] : []

          # The tree with what the block makes of each leaf, without the questions that no longer matter.
          def self.map(tree, &)
            return yield(tree) unless tree.is_a?(Choice)

            yes = map(tree.yes, &)
            no = map(tree.no, &)
            yes == no ? yes : Choice.new(condition: tree.condition, yes:, no:)
          end
        end

        # Follows the app's code with the prover (RFC 0007), and keeps what it does on each path that some value takes.
        class Following
          # More paths than this would give a formula that nobody can read.
          MAX_PATHS = 20_000
          MAX_STATUSES = 1_000
          WHICH = :"which statuses"
          OUTSIDE = Object.new.freeze
          TRUE = Prover::Term.apply(:"=", Prover::Term::Constant.new(0), Prover::Term::Constant.new(0))
          FALSE = Prover::Term.apply(:not, TRUE)
          # No value gets here. It is written as any other place that wasn't followed, and listed: a rule that contradicts another
          # one can lead to it.
          IMPOSSIBLE = Unfollowed.new(where: "the app", reason: "no state and no input that the rules allow get here")
          private_constant :MAX_PATHS, :MAX_STATUSES, :WHICH, :OUTSIDE, :TRUE

          # What was followed: a tree for each combination of the subjects' statuses.
          Result = Data.define(:owners, :trees) do
            # @implements Result

            # One tree for all of them, which asks for a status only where it matters. A status in which nothing can happen says
            # nothing.
            def tree
              possible = trees.reject { |_, tree| tree.equal?(IMPOSSIBLE) }
              return IMPOSSIBLE if possible.empty?

              same_status(possible) || join(owners, possible)
            end

            # What holds of the unknowns when the code gives true, in these statuses. It says nothing where the code wasn't
            # followed.
            def holds(statuses) = Following.term(trees.fetch(statuses))

            private

            # What only asks whether two states have the same status, and not which one.
            def same_status(trees)
              first, second = owners
              return unless first && second && trees.size > 1

              same = trees.select { |statuses, _| statuses.fetch(0) == statuses.fetch(1) }.values.uniq
              other = trees.reject { |statuses, _| statuses.fetch(0) == statuses.fetch(1) }.values.uniq
              return unless same.size == 1 && other.size == 1 && same != other

              Choice.new(condition: SameStatus.new(owner: first, other: second), yes: same.fetch(0), no: other.fetch(0))
            end

            def join(owners, trees)
              owner, *rest = owners
              return trees.fetch([]) unless owner

              under = trees.keys.map(&:first).uniq.to_h do |status|
                [status, join(rest, trees.select { |statuses, _| statuses.first == status }.transform_keys { |statuses| statuses.drop(1) })]
              end
              # What most of them have in common comes last, as what is left.
              *groups, last = under.keys.group_by { |status| under.fetch(status) }.sort_by.with_index { |group, at| [group.last.size, at] }
              raise ArgumentError, "no status" unless last

              groups.reverse.reduce(last.first) do |no, group|
                yes, statuses = group
                Choice.new(condition: InStatus.new(owner:, statuses: statuses.compact), yes:, no:)
              end
            end
          end

          # A tree of true and false as a condition of the solver's.
          def self.term(tree)
            case tree
            when Choice
              asked = tree.condition
              raise ArgumentError, "a tree that is already joined" unless asked.is_a?(Prover::Term::Application)

              Prover::Term.apply(:ite, asked, term(tree.yes), term(tree.no))
            when false then FALSE
            else TRUE
            end
          end

          # `folder` is the app's, for the places in its code.
          def initialize(solver, folder)
            @solver = solver
            @folder = folder
            @impossible = Hash.new
          end

          # Runs the block with what stands for each subject: a state, or the values of its fields by name. `place` is where
          # the code is, for a path that doesn't say, and `result` turns what the block gives into what the tree keeps.
          #
          # `knowing` gives what holds then, by the statuses. With the fields' limits, it only rules out a path that can't be
          # followed. It simplifies nothing: a rule that says the same as a limit would come back as TRUE, and be lost for
          # whoever changes the limit in the spec. With `limited`, the code only gets values within the limits. An effect needs
          # it: evolve looks at the limits of every field again.
          #
          # `blind` turns what the block gives into what a path that reads no status must end with in every combination. An
          # effect leaves out the status after, which Pinky's machine moves.
          def follow(subjects, place:, limited: false, knowing: ->(_) { [] }, result: ->(value) { value }, blind: result, &code)
            gap = subjects.filter_map(&:aggregate).filter_map { |aggregate| Proof.own_making(aggregate) || Subject.own_reader(aggregate) }.first
            many = too_many(subjects, place)
            combinations = many ? [subjects.map { |subject| subject.statuses.first }] : combine(subjects.map(&:statuses))
            gap ||= many
            unknowns = subjects.map { |subject| Proof::Limited.new(subject.owner, subject.fields) }
            found = gap ? combinations.map { [] } : with_memory(place, code) { |watched| explore(subjects, unknowns, combinations, limited, place, blind, &watched) }
            limits = unknowns.flat_map(&:limits)
            trees = combinations.zip(found).to_h do |statuses, paths|
              tree = gap ? unfollowed(gap, place) : grow(paths.to_a, 0, place, result)
              [statuses, prune(tree, limited ? limits : [], limits + knowing.call(statuses))]
            end
            Result.new(owners: subjects.map(&:owner), trees:)
          end

          # A place in the app's code, from its folder.
          def written(place) = Layout.utf8(place.to_s).delete_prefix("#{@folder}/")

          private

          # The prover lets a NoMemoryError through, since it can come from the machine. One that the app's code ended with is no answer,
          # and gets words. Any other is Pinky's own, and stays as it is.
          def with_memory(place, code)
            # escape: Steep has to be told what nil is for.
            ended = nil #: NoMemoryError?
            yield(lambda do |*given|
              code.call(*given)
            rescue NoMemoryError => e
              ended = e
              raise
            end)
          rescue NoMemoryError => e
            raise unless e.equal?(ended)

            # One that Ruby raises itself has no backtrace.
            line = app_line(e)
            raise NoAnswer.new("The app can't be exported: #{e.message} (#{e.class}), #{line ? "at #{written(line)}" : "in what #{written(place)} runs"}.",
                               "if the app's own code doesn't explain it, report this to Pinky.")
          end

          # Each status of each state is followed apart, so a rule about many states can't be followed.
          def too_many(subjects, place)
            count = subjects.map { |subject| subject.statuses.size }.reduce(1, :*)
            return if count <= MAX_STATUSES

            Prover::NoTranslation.new(reason: "it is about states that can be in #{count} combinations of statuses, and at most #{MAX_STATUSES} are followed", location: place)
          end

          def combine(lists)
            first, *rest = lists
            first ? first.product(*rest) : [[]]
          end

          # The paths for each combination of statuses, from one exploration: starting one takes longer than most walks. An
          # unknown number says which combination a walk is about, and its first questions settle it.
          #
          # A status is no unknown, so the code that keeps one between walks is caught in two ways (#356). Each state notes when
          # its status is read for the app's code: one of an earlier walk stops the walk, and all of them, as a kept number does.
          # And a path on which no status is read does the same in every combination, when the code is pure. Pinky's machine
          # reads the status on every path of an effect, so its own reads don't count (#439): a status that decide or evolve
          # copied would answer for all of them.
          def explore(subjects, unknowns, combinations, limited, place, blind)
            # escape: an empty list doesn't say what it will hold.
            read = [] #: Array[bool]
            # escape: as for read, why code ran past the reader, once some did.
            passed = nil #: String?
            # escape: as for read. The methods that read the status past its reader, found before the walks for the subjects.
            # Another module's state that a walk meets is looked at there.
            readers = {} #: Hash[kind, Hash[Symbol, String]]
            subjects.filter_map(&:aggregate).each do |aggregate|
              Subject.noting_events(aggregate)
              readers[aggregate] = Subject.past_readers(aggregate)
            end
            exploring = true
            paths = Prover::Exploration.paths(WHICH, *unknowns.flat_map(&:names), max_paths: MAX_PATHS) do |which, *integers|
              read << false
              walk = read.size - 1
              range = 0...combinations.size
              statuses = combinations.fetch(Following.settle(which, range))
              values = unknowns.map { |unknown| unknown.symbolic(integers.shift(unknown.names.size)) || raise(ArgumentError, "limits were asked for") }
              next OUTSIDE if limited && !subjects.each_with_index.all? { |subject, at| subject.within?(values.fetch(at)) }

              seen = lambda do
                next unless exploring && for_the_app?(caller_locations(2).to_a)

                read[walk] = true
                Following.settle(which, range) # The same questions again, which an earlier walk can't answer any more.
              end
              past = ->(why) { passed ||= why if exploring }
              note = ->(aggregate, state) { Subject.noting(aggregate, state, seen, past, readers) }
              given = subjects.each_with_index.map { |subject, at| subject.make(values.fetch(at), statuses.fetch(at), note) }
              before = Thread.current[WALK]
              begin
                Thread.current[WALK] = note
                Proof::Ending.watched { Current.judging { yield(*given) } }
              ensure
                Thread.current[WALK] = before
              end
            end
            exploring = false
            # One that no walk could start, or that the code's own changes ended, says nothing of any combination.
            stopped = paths.find { |path| path.outcome.is_a?(Prover::NoTranslation) && path.conditions.empty? }
            stopped ||= paths.last if paths.size > MAX_PATHS
            stopped ||= paths.first&.with(outcome: Prover::NoTranslation.new(reason: passed, next_step: "read the status with the reader that the machine gives", location: place)) if passed
            stopped ||= changing(paths, read, combinations.size, place, blind)
            return combinations.map { [stopped.with(conditions: [])] } if stopped

            settled = paths.group_by { |path| Following.settled(path.conditions, 0...combinations.size) }
            combinations.each_index.map do |at|
              settled.fetch(at).map { |path| path.with(conditions: path.conditions.reject { |condition| Formula.unknowns(condition) == [WHICH] }) }
            end
          end

          # Whether the status was read for the app's code, from these frames of the walk: not by Pinky's machine alone, which
          # reaches it through Machine#status_of. What the app's own code reads through it counts, as does what Pinky reads to
          # show the app, such as what a flow's rule sees of another module. The frames before the walk was started don't
          # count: `pnk` may be run from the app's folder.
          def for_the_app?(frames)
            walk = frames.take_while { |frame| frame.path != __FILE__ }
            walk.any? { |frame| Layout.utf8(frame.absolute_path || frame.path.to_s).start_with?("#{@folder}/") } ||
              walk.none? { |frame| frame.base_label == "status_of" && frame.path.to_s.end_with?(MACHINE) }
          end

          # A path that ends them all when the code isn't pure, or nil: a path that read no status isn't the same in every
          # combination, with the same questions, answered the same, and the same end.
          def changing(paths, read, count, place, ending)
            blind = paths.zip(read).group_by { |path, _| Following.settled(path.conditions, 0...count) }.transform_values do |found|
              found.reject { |_, seen| seen }.map do |path, _|
                [path.conditions.reject { |condition| Formula.unknowns(condition) == [WHICH] }, outcome(path.outcome, place, ending)]
              end.tally
            end
            return if blind.size == count && blind.values.uniq.size < 2

            paths.first&.with(outcome: Prover::NoTranslation.new(reason: Prover::Walk::CHANGING, next_step: Prover::Walk::PURE, location: place))
          end

          # The place in `range` that a walk is about, asked by halves.
          def self.settle(which, range)
            return range.first if range.size == 1

            middle = range.first + (range.size.to_i / 2)
            settle(which, which < middle ? range.first...middle : middle...range.end)
          end

          # The same, from what a walk was answered.
          def self.settled(conditions, range)
            conditions.each do |condition|
              return range.first if range.size == 1

              middle = range.first + (range.size.to_i / 2)
              range = question(condition) == condition ? range.first...middle : middle...range.end
            end
            range.first
          end

          # What a walk was asked, whatever it answered.
          def self.question(condition)
            raise ArgumentError, "#{condition} is no question" unless condition.is_a?(Prover::Term::Application)
            return condition unless condition.function == :not

            asked = condition.arguments.first
            asked.is_a?(Prover::Term::Application) ? asked : raise(ArgumentError, "#{condition} is no question")
          end

          # The paths that share their first `depth` answers, as one tree.
          def grow(paths, depth, place, result)
            ended = paths.select { |path| path.conditions.size == depth }
            if ended.any?
              last = paths.size == 1 ? paths.fetch(0) : ended.find { |path| path.outcome.is_a?(Prover::NoTranslation) }
              raise ArgumentError, "a path ends where another goes on" unless last

              return outcome(last.outcome, place, result)
            end

            asked = Following.question(paths.fetch(0).conditions.fetch(depth))
            yes, no = paths.partition { |path| path.conditions.fetch(depth) == asked }
            Choice.new(condition: asked, yes: grow(yes, depth + 1, place, result), no: grow(no, depth + 1, place, result))
          end


          def outcome(outcome, place, result)
            case outcome
            when Prover::Returned then OUTSIDE.equal?(outcome.value) ? IMPOSSIBLE : result.call(outcome.value)
            when Prover::Raised
              line = app_line(outcome.error)
              said = outcome.error.message.lines.first.to_s.strip
              Unfollowed.new(where: written(line || place), reason: "it fails there, with #{outcome.error.class}: #{said}")
            else unfollowed(outcome, place)
            end
          end

          # Where in the app's code an error comes from, or nil.
          def app_line(error) = error.backtrace.to_a.map { |frame| Layout.utf8(frame) }.filter_map { |frame| frame[/\A.+?:\d+/] if frame.start_with?("#{@folder}/") }.first

          def unfollowed(gap, place)
            Unfollowed.new(where: written(Layout.utf8(gap.location).start_with?("#{@folder}/") ? gap.location : place), reason: gap.reason)
          end

          # The tree without the answers that no value gives.
          def prune(tree, known, knowing)
            case tree
            when Choice
              asked = tree.condition
              raise ArgumentError, "a tree that is already joined" unless asked.is_a?(Prover::Term::Application)

              no = [*known, Prover::Term.apply(:not, asked)]
              return prune(tree.no, no, knowing) if impossible?(related(asked, known))
              return prune(tree.yes, [*known, asked], knowing) if impossible?(related(no.fetch(-1), known))

              sides = [prune(tree.yes, [*known, asked], knowing), prune(tree.no, no, knowing)]
              left = sides.reject { |side| side.equal?(IMPOSSIBLE) }
              return left.empty? ? IMPOSSIBLE : left.fetch(0) if left.uniq.size < 2

              Choice.new(condition: asked, yes: sides.fetch(0), no: sides.fetch(1))
            when Unfollowed then impossible?(known + knowing) ? IMPOSSIBLE : tree
            else tree
            end
          end

          # The condition with those of `known` that can have to do with it, through the unknowns that they share. The others can
          # hold whatever it says, since those of `known` can all hold at once.
          def related(asked, known)
            names = Formula.unknowns(asked).uniq
            left = known
            loop do
              near, left = left.partition { |condition| Formula.unknowns(condition).intersect?(names) }
              return [*(known - left), asked] if near.empty?

              names |= near.flat_map { |condition| Formula.unknowns(condition) }
            end
          end

          # The same questions come back for each status.
          def impossible?(conditions)
            @impossible.fetch(conditions) do
              names = conditions.flat_map { |condition| Formula.unknowns(condition) }.uniq
              @impossible[conditions] = @solver.ask(conditions, names).is_a?(Prover::Unsatisfiable)
            end
          end
        end
      end
    end
  end
end
