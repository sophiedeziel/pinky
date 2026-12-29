# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Connection
        # The forms of a call that Pinky can work out. Any other one is refused, with the reason: a change that isn't seen would be
        # a mistake that isn't named. Each method gives what is wrong, or nil.
        class Shapes
          SAYS = %i[primed unchanged].freeze
          # What no action has in it. A :call is a definition that isn't there to read.
          NEVER = %i[always eventually weak_fairness strong_fairness call].freeze
          TYPES = %w[Int Nat STRING].freeze
          WORDS = { if: "an IF", all: "a \\A", case: "a CASE", label: "a condition" }.freeze
          private_constant :SAYS, :NEVER, :TYPES, :WORDS

          def initialize(whole, links, root)
            @whole = whole
            @links = links
            @root = root
          end

          # An action says what happens to a variable with x' = … or UNCHANGED, under /\, \/ and \E, and nowhere else.
          def effects(number)
            node = @whole.node(number)
            return if node.form == :unchanged
            return elsewhere(node.parts.fetch(1), "the new value of another variable") if @whole.effect?(number)
            return elsewhere(node.parts.fetch(0), "the set of a \\E") || effects(node.parts.fetch(1)) if node.form == :exists
            return node.parts.filter_map { |part| effects(part) }.first if listed?(number)

            elsewhere(number, WORDS.fetch(node.form) { node.form == :operator ? "a #{node.value}" : "a condition" })
          end

          # Whether it says what happens to a variable.
          def says?(number) = @whole.all(number).any? { |node| SAYS.include?(node.form) }

          # A value that a call of this module takes. An input comes from a constant of its own, and an id from every id that a caller
          # can give: a branch that narrows either hides what the call does with the rest (RFC 0016, "The numbers allowed, compared
          # and tried"). What the action does with an id says whose it is.
          def take(name, branch)
            set = branch.takes.fetch(name)
            created, asked = uses(name, branch.body)
            return "for a new record of #{created.join(" and of ")}" if created.size > 1
            return new_id(name, set, created.fetch(0), branch) if created.any?
            return if set == any_id || (asked.empty? && value?(set))

            kinds = asked.empty? ? [name.delete_suffix("_id")].select { |kind| @root.variables.key?(kind) } : asked
            wanted = given(kinds.fetch(0)) if kinds.size == 1
            return if wanted && wanted == set
            return "from another set than the ids that a caller can give: write DOMAIN #{kinds.first} \\cup #{ids(kinds.first)}_elsewhere" if wanted

            "from a set that Pinky can't work out: an input comes from a constant with its ASSUME, such as #{branch.named.name}_#{name} \\subseteq Int, and an id of any kind from AnyId_given"
          end

          # `Neighbours_change`, for these variables: any of their records change at once, or one at a time, each to any record of a set
          # (RFC 0016, "Exporting a slice"). Only what is said about the new records can narrow it.
          def neighbours(number, variables)
            opened = []
            while @whole.node(number).form == :exists
              opened << @whole.node(number).parts.fetch(0)
              number = @whole.node(number).parts.fetch(1)
            end
            parts = @whole.operator?(number, "/\\") ? @whole.node(number).parts : [number]
            effects, others = parts.reject { |part| @whole.node(part).form == :unchanged }.partition { |part| @whole.effect?(part) }
            changes = effects.to_h { |part| [@whole.changed(part), change(part)] }
            strange = variables.find { |variable| changes.key?(variable) && !changes[variable] }
            return "changes #{strange} in a form that Pinky doesn't know: write #{strange}' = new @@ #{strange}, with ids \\in SUBSET #{ids(strange) || "…Ids"} and new \\in [ids -> …]" if strange

            used = changes.values.compact
            return "takes a value from a set that no change uses" if opened.sort != used.flat_map { |_, _, sets| sets }.sort

            "has a condition that isn't about the new records" unless others.all? { |part| about?(part, used) }
          end

          private

          def listed?(number) = @whole.operator?(number, "/\\") || @whole.operator?(number, "\\/")

          def elsewhere(number, where)
            nodes = @whole.all(number)
            return "says what happens to a variable inside #{where}" if nodes.any? { |node| SAYS.include?(node.form) }

            "has a form that no action has" if nodes.any? { |node| NEVER.include?(node.form) }
          end

          # The variables that an action creates a record of with this id, and those that it looks for the id in.
          def uses(name, body)
            taken = @whole.number(:taken, name)
            created = []
            asked = []
            @whole.reached(body).each do |number|
              node = @whole.node(number)
              state = node.parts.first
              found = case node.form
                      when :apply then node.parts.last == taken
                      when :except then node.parts.drop(1).any? { |change| @whole.node(change).parts.fetch(1) == taken }
                      when :operator
                        created << variable(state) if node.value == "@@" && @whole.node(node.parts.fetch(1)).then { |one| one.value == ":>" && one.parts.first == taken }
                        state = @whole.node(node.parts.fetch(1)).parts.first if node.value == "\\in"
                        node.value == "\\in" && node.parts.first == taken && @whole.operator?(node.parts.fetch(1), "DOMAIN")
                      end
              asked << variable(state) if found && state
            end
            [created.uniq, asked.uniq]
          end

          # The variable whose state this is, through what a call did to it before.
          def variable(state)
            node = @whole.node(state)
            return node.value.to_s if node.form == :variable

            node.form == :except || @whole.operator?(state, "@@") ? variable(node.parts.fetch(0)) : "something else"
          end

          # Two new ids of one kind are never the same: each leaves out those before it.
          def new_id(name, set, variable, branch)
            before = branch.takes.keys.take_while { |one| one != name }.select { |one| uses(one, branch.body).first == [variable] }
            wanted = @whole.number(:operator, "\\", [@whole.number(:constant, ids(variable)), domain(variable)])
            wanted = @whole.number(:operator, "\\", [wanted, @whole.number(:set, nil, before.map { |one| @whole.number(:taken, one) })]) if before.any?
            return if set == wanted

            "from another set than the ids that no record has: write #{ids(variable)} \\ DOMAIN #{variable}#{", without #{before.join(", ")}" if before.any?}"
          end

          def ids(variable) = @root.constants.keys.find { |name| name.end_with?("Ids") && Links.snake(name.delete_suffix("Ids")) == variable }
          def domain(variable) = @whole.number(:operator, "DOMAIN", [@whole.number(:variable, variable)])

          def given(variable)
            name = ids(variable) or return
            @whole.union([domain(variable), @whole.number(:constant, "#{name}_elsewhere")])
          end

          def any_id
            sets = (@root.variables.keys - @links.outside(@root)).filter_map { |variable| given(variable) }
            @root.constants.key?(Links::OTHERS) ? @whole.union([*sets, @whole.number(:constant, Links::OTHERS)]) : nil
          end

          # A constant for an input, by the type that its ASSUME says.
          def value?(set)
            node = @whole.node(set)
            node.form == :constant && @root.assumptions.any? do |one|
              of, type = one.body.parts
              one.body.value == "\\subseteq" && of&.value == node.value && of.form == :constant && TYPES.include?(type&.value)
            end
          end

          # What a new state is made of: the new records, the ids that they are for, and the sets that both are from. Or nil.
          def change(effect)
            variable = @whole.changed(effect)
            state = @whole.node(effect).parts.fetch(1)
            return unless @whole.operator?(state, "@@")

            new, old = @whole.node(state).parts.then { |parts| [parts.fetch(0), @whole.node(parts.fetch(1))] }
            every = @whole.number(:constant, ids(variable))
            return unless old.form == :variable && old.value == variable
            return one_record(new, every) if @whole.operator?(new, ":>")

            records = @whole.node(new).parts.first if @whole.node(new).form == :bound
            changed, record = @whole.node(records).parts if records && @whole.node(records).form == :functions
            return unless changed && record && record_set?(record) && @whole.node(changed).form == :bound

            subset = @whole.node(changed).parts.fetch(0)
            [new, changed, [records, subset]] if @whole.operator?(subset, "SUBSET") && @whole.node(subset).parts == [every]
          end

          # `(id :> new) @@ passes_pass`
          def one_record(pair, every)
            id, new = @whole.node(pair).parts
            return unless id && new && [id, new].all? { |one| @whole.node(one).form == :bound }

            record = @whole.node(new).parts.fetch(0)
            [new, id, [every, record]] if @whole.node(id).parts == [every] && record_set?(record)
          end

          def record_set?(number)
            node = @whole.node(number)
            node.form == :record_set && node.parts.none? { |part| @whole.node(part).then { |set| set.form == :nothing || (set.form == :set && set.parts.empty?) } }
          end

          # A condition about each new record: \A id \in ids : …, or about the one that there is.
          def about?(condition, used)
            node = @whole.node(condition)
            return listed_all(node.parts.fetch(1)).all? { |part| used.any? { |new, ids, _| ids == node.parts.first && @whole.reached(part).include?(new) } } if node.form == :all

            used.any? { |new, _, _| @whole.node(@whole.node(new).parts.fetch(0)).form == :record_set && @whole.reached(condition).include?(new) }
          end

          def listed_all(number) = @whole.operator?(number, "/\\") ? @whole.node(number).parts : [number]
        end
      end
    end
  end
end
