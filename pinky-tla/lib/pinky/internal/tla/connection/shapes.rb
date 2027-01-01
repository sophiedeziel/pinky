# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Connection
        # The forms of a call that Pinky can work out. Any other one is refused, with the reason: a change that isn't seen would be
        # a mistake that isn't named. Each method gives what is wrong, or nil.
        class Shapes
          SAYS = %i[primed unchanged].freeze
          WORDS = { if: "an IF", all: "a \\A", case: "a CASE", label: "a condition" }.freeze
          OPEN = "NotFollowed"
          private_constant :SAYS, :WORDS

          def initialize(whole, links, root, statuses)
            @statuses = statuses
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
            created, asked, denied = uses(name, branch.body)
            return "for a new record of #{created.join(" and of ")}" if created.size > 1
            return new_id(name, set, created.fetch(0), branch) if created.any?
            return new_id(name, set, denied.fetch(0), branch) if asked.empty? && denied.size == 1
            return if set == any_id || (asked.empty? && value?(set))

            kinds = asked
            return if kinds.size == 1 && given(kinds.fetch(0)) == set
            if kinds.empty? && named(name).any?
              return "and Pinky can't see what it does with it: a new record is #{named(name).first}' = #{named(name).first} @@ (#{name} :> …), and any other id is looked for with \\in DOMAIN"
            end
            if kinds.size == 1 && ids(kinds.fetch(0))
              return "from another set than the ids that a caller can give: write DOMAIN #{kinds.first} \\cup #{ids(kinds.first)}_elsewhere"
            end

            "from a set that Pinky can't work out: an input comes from a constant with its ASSUME, such as #{branch.named.name}_#{name} \\subseteq Int for a number or \\subseteq STRING for a text, and an id of any kind from AnyId_given"
          end

          # Whether a half can take a value from this set: a constant for an input, what nobody could follow, or every id that a caller can
          # give, also with those that the flow has just made.
          def open?(set)
            return true if @whole.operator?(set, OPEN) || value?(set) || @whole.node(set).value == Links::OTHERS

            made = @whole.operator?(set, "\\cup") ? @whole.node(set).parts.reject { |part| @whole.node(part).form == :set } : [set]
            all = @whole.union(made)
            all == any_id || @root.variables.each_key.any? { |variable| given(variable) == all }
          end

          # `Neighbours_change`, for these variables: any of their records change at once, or one at a time, each to any record of a set
          # (RFC 0016, "Exporting a slice"). Only what is said about the new records can narrow it. Gives what is wrong, or nil, then what
          # the report has to name although it isn't wrong: a rule that nobody has written yet, and where it is narrower than what the export
          # writes, which conformance compares with what the other modules do.
          def neighbours(number, variables)
            # escape: Steep has to be told what an empty list is for.
            opened = [] #: Array[Integer]
            while @whole.node(number).form == :exists
              opened << @whole.node(number).parts.fetch(0)
              number = @whole.node(number).parts.fetch(1)
            end
            effects, others = listed_all(number).reject { |part| @whole.node(part).form == :unchanged }.partition { |part| @whole.effect?(part) }
            changes = effects.to_h { |part| [@whole.changed(part), change(part)] }
            strange = variables.find { |variable| !changes[variable] }
            return ["changes #{strange} in another form: write #{strange}' = new @@ #{strange}, with ids \\in SUBSET #{ids(strange) || "…Ids"} and new \\in [ids -> …]", [], []] if strange

            used = changes.values.compact
            return ["takes a value from a set that no change uses", [], []] if opened.sort != used.flat_map { |_, _, sets| sets }.sort

            open = others.flat_map { |part| @whole.reached(part) }.select { |part| @whole.operator?(part, OPEN) }.uniq
            return ["has a #{OPEN} that isn't #{OPEN}(\"where\", TRUE)", [], []] unless (open - others.flat_map { |part| alone(part) }.select { |part| unwritten?(part) }).empty?
            return ["has a condition that isn't about the new records", [], []] unless others.all? { |part| about?(part, used) }

            single = changes.filter_map { |variable, made| variable if made && one?(made.fetch(0)) }
            [nil, open.map { |part| "keeps a rule that nobody has written yet, at #{@whole.node(@whole.node(part).parts.fetch(0)).value}" },
             single.map { |variable| "changes one record of #{variable} at a time, and one call may change several" } +
               used.flat_map { |_, _, sets| sets }.flat_map { |set| written_out(set, changes) }]
          end

          # The conditions of `Neighbours_change` that the export doesn't write, each with its line: what it says of the new records beyond
          # the rules of their aggregate (…_rules) and the ids that their id fields may hold. Such a rule narrows it, and the code may not keep it.
          def beyond(definition)
            body = definition.body
            body = body.parts.fetch(1) while body.form == :exists
            listed = body.form == :operator && body.value == "/\\" ? body.parts : [body]
            listed.reject { |one| exported?(one) }.map(&:line)
          end

          private

          def listed?(number) = @whole.operator?(number, "/\\") || @whole.operator?(number, "\\/")

          def elsewhere(number, where)
            nodes = @whole.all(number)
            return "says what happens to a variable inside #{where}" if nodes.any? { |node| SAYS.include?(node.form) }

            "asks TLC how far it is, with TLCGet, so it can be off after the first steps" if nodes.any? { |node| node.value == "TLCGet" }
          end

          # The variables that an id can be of by its name, when the action looks for it nowhere.
          def named(name) = name.end_with?("_id") ? @root.variables.keys.select { |one| "_#{one}".end_with?("_#{name.delete_suffix("_id")}") } : []

          # The variables that an action creates a record of with this id, those that it looks for the id in, and those that it refuses to
          # find it in.
          def uses(name, body)
            taken = @whole.number(:taken, name)
            # escape: Steep has to be told what an empty list is for.
            created = [] #: Array[String]
            # escape: the same.
            asked = [] #: Array[String]
            # escape: the same.
            denied = [] #: Array[String]
            looks = ->(number, word) { @whole.operator?(number, word) && @whole.node(number).parts.then { |one, all| one == taken && all && @whole.operator?(all, "DOMAIN") } }
            numbers = [body]
            numbers.each do |number|
              node = @whole.node(number)
              not_there = looks.call(number, "\\notin") ? number : (node.parts.find { |part| looks.call(part, "\\in") } if node.value == "~")
              denied << variable(@whole.node(@whole.node(not_there).parts.fetch(1)).parts.fetch(0)) if not_there
              numbers.concat(node.parts - numbers) unless not_there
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
            [created.uniq, asked.uniq, denied.uniq]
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

          # A constant for an input. What its ASSUME says is compared apart, for every spec.
          def value?(set)
            node = @whole.node(set)
            return false if node.form != :constant || node.value.to_s.match?(Links::IDS) || node.value == Links::OTHERS

            @root.assumptions.none? { |one| one.body.value == "\\subseteq" && one.body.parts.first&.value == node.value && one.body.parts.last&.value == "AnyId" }
          end

          # What a new state is made of: the new records, the ids that they are for, and the sets that both are from. Or nil.
          def change(effect)
            variable = @whole.changed(effect)
            state = @whole.node(effect).parts.fetch(1)
            return unless @whole.operator?(state, "@@")

            new, old = @whole.node(state).parts.then { |parts| [parts.fetch(0), @whole.node(parts.fetch(1))] }
            name = ids(variable) or return
            every = @whole.number(:constant, name)
            return unless old.form == :variable && old.value == variable
            return one_record(new, every) if @whole.operator?(new, ":>")

            records = @whole.node(new).parts.first if @whole.node(new).form == :bound
            changed, record = @whole.node(records).parts if records && @whole.node(records).form == :functions
            return unless records && changed && record && record_set?(record) && @whole.node(changed).form == :bound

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

          # The fields of the new records that come from a set which is written out, and not from the values to try. A status is
          # written out too, and has to have each one of the code.
          def written_out(set, changes)
            record = @whole.all(set).find { |node| node.form == :record_set } or return Array.new
            variable = changes.find { |_, made| made && made.fetch(2).include?(set) }&.first.to_s
            status, all = @statuses[@links.owner(@root, variable)]
            names = record.value.is_a?(Array) ? record.value : Array.new
            names.zip(record.parts).filter_map do |name, values|
              next if values.nil? || @whole.all(values).any? { |node| node.form == :constant }

              left = name == status ? all.to_a - @whole.all(values).map { |node| node.value.to_s } : Array.new
              next if name == status && left.empty?

              "tries only some values of #{variable}'s #{name}#{", without #{left.join(", ")}" if left.any?}, and other modules may set others"
            end
          end

          def record_set?(number)
            node = @whole.node(number)
            node.form == :record_set && node.parts.none? { |part| @whole.node(part).then { |set| set.form == :nothing || (set.form == :set && set.parts.empty?) } }
          end

          # A condition about each new record: \A id \in ids : …, or about the one that there is.
          def about?(condition, used)
            node = @whole.node(condition)
            return true if unwritten?(condition)
            return used.any? { |new, _, _| one?(new) && only?(condition, new) } unless node.form == :all

            listed_all(node.parts.fetch(1)).all? { |part| unwritten?(part) || used.any? { |new, ids, _| ids == node.parts.first && only?(part, new) } }
          end

          # Whether this is about a new record alone. The rest of the system counts for one thing: an id in it is one that is made.
          def only?(condition, new)
            return false unless @whole.reached(condition).include?(new)
            return true if @whole.all(condition).none? { |node| node.form == :variable }

            field, made = @whole.node(condition).parts
            any = any_id
            return false unless any && field && made && @whole.operator?(condition, "\\in") && @whole.node(field).form == :field && @whole.operator?(made, "\\cup")

            (@whole.node(any).parts - @whole.node(made).parts).empty?
          end

          # The conditions in this one that each have to hold: itself, or those of its \A.
          def alone(condition)
            node = @whole.node(condition)
            node.form == :all ? listed_all(node.parts.fetch(1)) : [condition]
          end

          # NotFollowed("app/crew.rb:12", TRUE), by which the export says that it couldn't write a rule. It is always true.
          def unwritten?(number)
            where, value = @whole.node(number).parts
            return false unless @whole.operator?(number, OPEN) && where && value

            @whole.node(where).form == :text && @whole.operator?(value, "TRUE")
          end

          def one?(new) = @whole.node(@whole.node(new).parts.fetch(0)).form == :record_set

          # What the export writes in Neighbours_change: what the variables become, a rule that nobody has written yet, the rules of the
          # aggregate of each new record, and which ids an id field of one may hold.
          def exported?(condition)
            return true if condition.form == :unchanged || (condition.form == :operator && condition.value == "=" && condition.parts.first&.form == :primed)
            last = condition.parts.last
            return true if %i[operator call].include?(condition.form) && condition.value == OPEN && last && last.form == :operator && last.value == "TRUE"

            inner = condition.form == :all ? condition.parts.fetch(1) : condition
            return true if inner.form == :call && inner.value.to_s.end_with?("_rules") && inner.parts.size == 1

            field, set = inner.parts
            return false unless field && set && field.form == :field

            inner.form == :operator && inner.value == "\\in" && all_of(set).any? { |one| one.form == :call && one.value == "AnyId_given" }
          end

          def all_of(expression) = [expression, *expression.parts.flat_map { |part| all_of(part) }]

          def listed_all(number) = @whole.operator?(number, "/\\") ? @whole.node(number).parts : [number]
        end
      end
    end
  end
end
