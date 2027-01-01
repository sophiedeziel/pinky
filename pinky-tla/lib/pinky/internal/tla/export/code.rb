# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # What the code of an app does, for each rule, guard and effect of a slice: the trees that Following gives.
        class Code
          # What one path of an operation comes to: the state after, by the names of its fields and its status, and its answers.
          Leaf = Data.define(:after, :answers)

          # One tree for each field of the state after, and for each answer.
          Effect = Data.define(:after, :answers)

          # What a flow's rules see of an aggregate of `kind`: the owners of its states before and after the flow. Nothing is
          # `before` for one that the flow creates.
          Seen = Data.define(:kind, :before, :after) do
            # @implements Seen

            def states = [before, after].compact.map { |owner| Subject.state(owner, kind) }
          end

          NO_RULE = Rule.new(sentence: "no rule at all", condition: ->(*) { true })
          STRIPPED = "it keeps what strip leaves of a text, which TLA+ has no word for"
          UNWRITTEN = "it keeps a text that TLA+ can't write, or that TLC and Ruby count in two ways"
          # What stands for a text answers no question but a text's, so Ruby's own method is asked.
          READ = Kernel.instance_method(:instance_variable_get)
          private_constant :READ, :Leaf, :NO_RULE, :STRIPPED, :UNWRITTEN

          # `folder` is the app's, for the places in its code.
          def initialize(solver, folder)
            @solver = solver
            @effects = {}
            @passing = {}
            @allowed = {}
            @following = Following.new(solver, folder)
            @invariants = {}
            @guards = {}
          end

          # What an operation is given: a state that its machine lets through, unless it creates, and its input.
          def self.subjects(operation, statuses = statuses(operation))
            input = Subject.input(operation.input)
            operation.verb == :creates ? [input] : [Subject.state("before", operation.aggregate, statuses), input]
          end

          # The statuses from which the machine lets the operation go ahead.
          def self.statuses(operation)
            machine = operation.aggregate.machine
            machine && operation.verb == :changes ? machine.statuses_for(operation.emits) : Subject.statuses(operation.aggregate)
          end

          # Each invariant, with what was followed of it, about a state called `owner`.
          def invariants(kind, owner = "before")
            @invariants[[kind, owner]] ||= kind.invariants.to_h do |rule|
              [rule, @following.follow([Subject.state(owner, kind)], place: place(rule)) { |state| rule.holds?(state) }]
            end
          end

          # Each guard that the app wrote. One that the prover can't follow for some values doesn't count when an earlier guard
          # refuses them, nor in a status that the machine doesn't let through. What the guard says of such a status is kept, as it
          # would matter once the machine lets it through.
          def guards(operation)
            subjects = Code.subjects(operation, Subject.statuses(operation.aggregate))
            @guards[operation] ||= operation.guards.each_with_object(Hash.new) do |guard, before|
              passed = past(operation, before.values)
              knowing = ->(statuses) { operation.verb == :creates || Code.statuses(operation).include?(statuses.fetch(0)) ? passed.call(statuses) : [Following::FALSE] }
              before[guard] = @following.follow(subjects, place: place(guard), knowing:) { |*given| guard.holds?(*given) }
            end
          end

          # What the operation does once its guards let it.
          def effect(operation) = @effects[operation] ||= follow_effect(operation)

          # Each postcondition of an operation, about any two states.
          def postconditions(operation)
            kind = operation.aggregate
            subjects = [Subject.state("before", kind), Subject.state("after", kind), Subject.input(operation.input)].drop(operation.verb == :creates ? 1 : 0)
            # The state before was stored, so it keeps the rules.
            stored = lambda do |statuses|
              kept(subjects.take(1), statuses)
            end
            operation.postconditions.to_h do |rule|
              [rule, @following.follow(subjects, place: place(rule), knowing: stored) { |*given| rule.holds?(*given) }]
            end
          end

          # Each postcondition of a flow, about any states of what it touches. `seen` has a Seen for each name that its rules know
          # an aggregate by. A name in `split` may stand for two aggregates.
          def flow_postconditions(flow, seen, split)
            plan = flow.plan
            states = seen.values.flat_map(&:states)
            hidden = plan.sights.select { |_, sight| sight.hidden? }.keys
            shown = seen.except(*hidden, *split)
            flow.postconditions.to_h do |rule|
              found = @following.follow([*states, Subject.input(plan.input)], place: place(rule)) do |*given|
                by_owner = states.map(&:owner).zip(given).to_h
                before = shown.to_h { |name, one| [name, plan.sights.fetch(name).of(by_owner[one.before])] }
                after = shown.to_h { |name, one| [name, plan.sights.fetch(name).of(by_owner[one.after])] }
                rule.holds?(Internal::Seen.new(before, hidden, split), Internal::Seen.new(after, hidden, split), given.last)
              end
              [rule, found]
            end
          end

          # What every guard of the operation says yes to: the fields of a state that keeps the rules, unless it creates, and an
          # input. It is the solver's own choice, as small as it can be, or nil when there is none.
          def passing(operation)
            @passing.fetch(operation) do
              @passing[operation] = Code.combinations(operation).lazy.filter_map do |statuses|
                found(Code.subjects(operation), past(operation, guards(operation).values).call(statuses))
              end.first
            end
          end

          # The numbers in each record that an operation creates from the input that `passing` finds, by their fields. What wasn't
          # followed isn't among them.
          def created(operation)
            input = passing(operation)&.last or return {}

            model = input.each_with_object(Hash.new) do |(name, value), known|
              known[:"input #{name}"] = value.is_a?(String) ? value.length : value
              known[:"input #{name}, its characters"] = Prover::SymbolicText.number(value) if value.is_a?(String)
            end
            fields = operation.aggregate.fields.select { |field| field.type == Integer }
            fields.to_h { |field| [field.name, Code.number(effect(operation).after.fetch(field.name), model)] }.compact
          end

          # What a tree of numbers comes to with these values, or nil where it wasn't followed.
          def self.number(tree, model)
            while tree.is_a?(Choice)
              asked = tree.condition
              raise ArgumentError, "what an operation creates has no status before" unless asked.is_a?(Prover::Term::Application)

              tree = come_to(asked, model) ? tree.yes : tree.no
            end
            come_to(tree, model) unless tree.is_a?(Unfollowed)
          end

          # For each status, the fields of a state that keeps the rules, where there is one.
          def allowed(kind)
            state = [Subject.state("before", kind)]
            @allowed[kind] ||= Subject.statuses(kind).filter_map { |status| found(state, kept(state, [status]))&.fetch(0) }
          end

          # The questions about the characters of a text in a condition.
          def self.about_texts(term)
            return [] unless term.is_a?(Prover::Term::Application)
            return [term] if Formula.asked(term) || Formula.known(term) || Formula.compared(term)

            term.arguments.flat_map { |argument| about_texts(argument) }
          end

          # What such a question comes to with these values.
          def self.come_to(term, model)
            case term
            when Prover::Term::Unknown then model.fetch(term.name)
            when Prover::Term::Constant then term.value
            else
              one, two = values = term.arguments.map { |argument| come_to(argument, model) }
              case term.function
              when :and then values.all?
              when :or then values.any?
              when :not then !one
              when :abs then one.abs
              when :mod then one % two
              when :div then one / two
              when :+ then one + two
              when :- then two ? one - two : -one
              when :* then one * two
              when :"=" then one == two
              when :< then one < two
              else one <= two
              end
            end
          end

          def self.combinations(operation) = subjects(operation).map(&:statuses).then { |first, *rest| first.to_a.product(*rest) }

          # Whether each of these operations keeps the rule, for all values: the induction of RFC 0007, without its search for a
          # run that shows a break.
          def proved?(rule, operations)
            operations.any? { |operation| operation.verb == :creates } && operations.all? do |operation|
              judged = @following.follow(Code.subjects(operation), place: place(operation), limited: true, knowing: past(operation, []), result: ->(kept) { kept || broken }) do |*given|
                outcome = Transition.new(operation).judge(operation.verb == :creates ? nil : given.first, given.last, only: rule)
                !(outcome.is_a?(Transition::Broken) && outcome.rule.equal?(rule))
              end
              judged.trees.values.flat_map { |tree| Tree.leaves(tree) }.none?(Unfollowed)
            end
          end

          # Where a guard, a rule or an operation is, from the app's folder.
          def place(code)
            file, line = code.is_a?(Condition) ? code.condition.source_location : source(code)
            @following.written(file && line ? "#{file}:#{line}" : "the app")
          end

          private

          def follow_effect(operation)
            at = place(operation)
            creates = operation.verb == :creates
            ending = ->((before, outcome)) { leaf(before, outcome, at) }
            # The machine moves the status by the events. The app's code gives the events and the rest.
            blind = lambda do |(before, outcome)|
              done = leaf(before, outcome, at)
              done.is_a?(Leaf) ? [outcome.events.map(&:class), done.after.except(operation.aggregate.machine&.name), done.answers] : done
            end
            tree = @following.follow(Code.subjects(operation), place: at, limited: true, knowing: past(operation, guards(operation).values), result: ending, blind:) do |*given|
              before = creates ? nil : given.first
              [before, Transition.new(operation).unguarded(before, given.last, only: NO_RULE)]
            end.tree
            names = [*operation.aggregate.fields.map(&:name), operation.aggregate.machine&.name].compact.take(operation.verb == :reads ? 0 : operation.aggregate.fields.size + 1)
            Effect.new(after: names.to_h { |name| [name, part(tree) { |done| done.after.fetch(name) }] },
                       answers: operation.answers.keys.to_h { |name| [name, part(tree) { |done| done.answers.fetch(name) }] })
          end

          def source(operation)
            return operation.instance_method(:decide).source_location if operation.verb != :reads

            file, line = Object.const_source_location(operation.name.to_s)
            [file, line] if file && line
          end

          # What holds once these guards said yes: they do, and so do the rules of the state.
          def past(operation, guards)
            lambda do |statuses|
              guards.map { |found| found.holds(statuses) } + kept(Code.subjects(operation), statuses)
            end
          end

          # The rules of the states among these subjects. A state that breaks one is never stored.
          def kept(subjects, statuses)
            subjects.zip(statuses).flat_map do |subject, status|
              kind = subject.aggregate
              rules = kind ? invariants(kind, subject.owner).values : Array.new
              rules.map { |found| found.holds([status]) }
            end
          end

          # Values for the fields of these subjects with which the conditions hold, or nil. Small ones are asked for first.
          def found(subjects, conditions)
            unknowns = subjects.map { |subject| Proof::Limited.new(subject.owner, subject.fields) }
            names = unknowns.flat_map(&:names)
            conditions += unknowns.flat_map(&:limits) + unknowns.flat_map { |one| one.short(Numbers::LONGEST) }
            numbers = subjects.flat_map do |subject|
              subject.fields.select { |field| field.type == Integer }.map { |field| Prover::Term::Unknown.new(:"#{subject.owner} #{field.name}") }
            end
            [5, 100, nil].each do |most|
              small = most ? numbers.map { |number| Prover::Term.apply(:<=, number, Prover::Term::Constant.new(most)) } : Array.new
              answer = @solver.ask(conditions + small, names)
              next unless answer.is_a?(Prover::Satisfiable)

              asked = conditions.flat_map { |condition| Code.about_texts(condition) }.uniq
              told = asked.map { |question| Code.come_to(question, answer.model) ? question : Prover::Term.apply(:not, question) }
              return unknowns.map { |one| one.plain(answer.model, [], told) }
            end
            nil
          end

          def broken = Unfollowed.new(where: "", reason: "it breaks the rule")

          def leaf(before, outcome, at)
            return Unfollowed.new(where: at, reason: "it #{outcome.problem}") if outcome.is_a?(Transition::Broken)
            return Unfollowed.new(where: at, reason: "it refuses there") unless outcome.is_a?(Transition::Accepted)

            after = outcome.after
            status = after.class.machine&.name
            fields = after.class.fields.to_h { |field| [field.name, written(after.instance_variable_get(:"@#{field.name}"), at)] }
            same = ->(value) { value.is_a?(Symbol) && before && status && before.instance_variable_get(:"@#{status}") == value }
            keep = ->(value) { same.call(value) ? Prover::Term::Unknown.new(:"before #{status}") : written(value, at) }
            Leaf.new(after: status ? { **fields, status => keep.call(after.instance_variable_get(:"@#{status}")) } : fields, answers: outcome.value.transform_values(&keep))
          end

          # A value as a term, a known text or a status. Only the prover knows how a value was computed.
          def written(value, at)
            case value
            when Prover::StrippedText then Unfollowed.new(where: at, reason: STRIPPED)
            when Prover::SymbolicText then READ.bind_call(READ.bind_call(value, :@characters), :@term)
            when Prover::SymbolicId then READ.bind_call(READ.bind_call(value, :@number), :@term)
            when Prover::SymbolicInteger then READ.bind_call(value, :@term)
            when Integer then Prover::Term::Constant.new(value)
            when Symbol then value
            when String then Formula.quoted(value) ? Text.new(value:) : Unfollowed.new(where: at, reason: UNWRITTEN)
            else Unfollowed.new(where: at, reason: "it keeps a #{value.class}, which the export has no word for")
            end
          end

          # A leaf that isn't one is what wasn't followed.
          def part(tree) = Tree.map(tree) { |done| done.is_a?(Leaf) ? yield(done) : done }
        end
      end
    end
  end
end
