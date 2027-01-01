# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Design
        # What pnk spec checks beside the rules, written as a module that EXTENDS the spec, for TLC to check in the same run (RFC 0016,
        # "A call and a step", "Checking a spec" and "Flows"):
        #
        # - **Each call, part by part.** From every state that TLC reaches, every call of each branch of Operations and Environment: as soon
        #   as a part of a flow is allowed, its _ensures holds of the state after it, and so do the rules of the spec's own file that read
        #   that state. Then the _ensures of the operation or the flow itself, for every call that is accepted, also one that changes nothing.
        #   A state between two parts is nobody's to see, so the requirements aren't checked there.
        # - **Each condition with a label that refuses a call.** A probe is an action that changes nothing, and can be taken where the
        #   conditions before it hold and it doesn't, for some call. TLC's coverage says which probes were ever taken. They are in Next, so
        #   the checks are run with INIT and NEXT: they add no state, and no step that changes something.
        # - **The ASSUMEs of the specs that this one uses,** with the values given here. TLC checks only those of the spec that it runs and of
        #   what it EXTENDS.
        #
        # With a bound on steps, a call is only tried where one more step is within the bound.
        class Checks
          # A condition with a label, where it is written.
          Condition = Data.define(:label, :definition, :unit, :line) do
            # @implements Condition

            def to_s = "#{unit}.tla:#{line}: #{label}, in #{definition}"
          end

          # What an invariant of the checks says: a call of `action` keeps `check`, after `part` when it is a part of a flow.
          Call = Data.define(:action, :check, :part)

          # A definition, the module where it is written, and how the spec sees that module.
          Found = Data.define(:definition, :unit, :scope)

          # What the checks module brings besides the spec's own names.
          STANDARD = %w[Int Nat Len Append Head Tail SubSeq Seq Cardinality IsFiniteSet Print PrintT Assert JavaTime TLCGet TLCSet Permutations SortSeq
                        RandomElement Any ToString TLCEval Blank Sum Count NotCompared NotFollowed BOOLEAN STRING TRUE FALSE].freeze
          # TLC's coverage of an action: <Pinky_probe_3 line 40, col 1 to line 40, col 13 of module Pinky_Bank>: 0:6
          COVERED = /\A<(\w+) line \d+, col \d+ to line \d+, col \d+ of module (\w+)>: \d+:(\d+)\z/
          COVERAGE_STARTS = 2201
          COVERAGE_OF_NEXT = 2772
          # Assumption line 7, col 8 to line 7, col 40 of module Pinky_Ferry is false.
          FALSE_ASSUMPTION = /Assumption line (\d+), col \d+ to line \d+, col \d+ of module (\w+) is false/
          private_constant :STANDARD, :COVERED, :COVERAGE_STARTS, :COVERAGE_OF_NEXT, :FALSE_ASSUMPTION

          attr_reader :name

          # `rules` are the rules of the spec's own file that the .cfg lists as invariants, and `bound` the bound on steps, or nil. With
          # `deadlock`, TLC reports a state from which no step can be taken, and a probe is only taken where Next can be too.
          # `folder` is that of the spec, for the places that a refusal names.
          def initialize(spec, rules:, bound:, deadlock: false, folder: ".")
            @folder = folder
            @spec = spec
            @root = spec.root
            @rules = rules
            @bound = bound
            @deadlock = deadlock
            taken = spec.modules.values.flat_map { |unit| [*unit.definitions.map(&:name), *unit.constants.keys, *unit.variables.keys, *unit.instances.filter_map(&:name)] }
            @prefix = free(taken)
            @name = "#{@prefix}#{@root.name}"
            @printer = Printer.new(taken + STANDARD)
            @lines = ["---- MODULE #{@name} ----", "\\* What pnk spec checks beside the rules of #{@root.name}. Pinky writes it for each run.", "EXTENDS #{@root.name}, TLC"]
            @count = 0
            @calls = {}
            @probes = [] # Each probe's name, and its condition.
            @assumed = {} # The line of each ASSUME here, with the module and the line where it is written.
            @refusals = {}
            @reads = {}
            @unprobed = [] #: Array[Condition] # escape: Steep has to be told what an empty list is for.
            build
          end

          # The text of the module.
          def text = "#{@lines.join("\n")}\n====\n"

          # The invariants to list in the .cfg, in the order in which they are to be checked.
          def invariants = @calls.keys

          # What TLC takes as Next: the spec's own, with the probes.
          def next_action = @probes.any? ? "#{@prefix}next" : "Next"

          # What the invariant `name` checks, or nil when it isn't one of these.
          def call(name) = @calls[name]

          # Each condition that no call ever refused, by TLC's last coverage, in the order of the spec.
          def never_refused(messages)
            last = messages.all.rindex { |message| message.code == COVERAGE_STARTS } or return []
            taken = messages.all.drop(last).select { |message| message.code == COVERAGE_OF_NEXT }.filter_map { |message| message.text.match(COVERED) }
                            .select { |found| found[2] == @name && found[3].to_i.positive? }.to_set { |found| found[1] }
            refused = @probes.select { |_, probe| taken.include?(probe) }.map(&:first).to_set
            @probes.map(&:first).uniq.reject { |condition| refused.include?(condition) }
          end

          # Each condition with a label that no probe is about, since it isn't a part of a /\ list.
          attr_reader :unprobed

          # The module and the line of the ASSUME that TLC found false here, or nil.
          def false_assumption(said)
            found = said.match(FALSE_ASSUMPTION) or return
            @assumed[found[1].to_i] if found[2] == @name
          end

          private

          def build
            assumptions
            branches = %w[Operations Environment].flat_map { |name| @root.definitions.find { |one| one.name == name }&.then { |one| flat(one.body, "\\/") } || [] }
            branches.each { |branch| check_branch(branch) }
            refusals_line
          end

          # Pinky_, or Pinky1_ and so on: no name of the spec starts with it, and no module has the name of the checks.
          def free(taken)
            number = 0
            number += 1 while (taken + @spec.modules.keys.map { |name| "#{name}_" }).any? { |one| one.start_with?(number.zero? ? "Pinky_" : "Pinky#{number}_") }
            number.zero? ? "Pinky_" : "Pinky#{number}_"
          end

          def fresh(what) = "#{@prefix}#{what}_#{@count += 1}"
          def add(text) = @lines.concat(text.split("\n"))
          def guard = @bound ? "TLCGet(\"level\") < #{@bound} => " : ""

          def write(expression, scope, locals)
            @printer.write(expression, scope, locals)
          rescue Printer::Unwritten => e
            raise NoAnswer.new("Pinky can't write the checks of #{@root.name}.tla: it can't write #{e.message} again.", "tell Pinky's maintainers, with the spec.")
          end

          # The ASSUMEs of every module that the spec uses through INSTANCE, directly or not, as the spec sees them.
          def assumptions = visit(@root, Printer::ROOT, true)

          # `checked` says that TLC checks its ASSUMEs itself: those of the spec and of what it EXTENDS.
          def visit(unit, scope, checked)
            unit.assumptions.each { |assumption| assume(unit, scope, assumption) } unless checked
            unit.extends.filter_map { |name| @spec.modules[name] }.each { |other| visit(other, scope, checked) }
            unit.instances.each do |instance|
              other = @spec.modules[instance.of] or next
              visit(other, Printer::Scope.new(prefix: instance.name ? "#{scope.prefix}#{instance.name}!" : scope.prefix, with: instance.with, outer: scope), false)
            end
          end

          def assume(unit, scope, assumption)
            @assumed[@lines.size + 1] = [unit.name, assumption.line]
            add("ASSUME #{write(assumption.body, scope, {})}")
          end

          def flat(expression, operator) = expression.form == :operator && expression.value == operator ? expression.parts.flat_map { |part| flat(part, operator) } : [expression]

          # A branch is \E … : Action(…), with LETs between. One that calls no action has nothing to check here.
          def check_branch(branch)
            inner = branch
            inner = inner.parts.last || inner while %i[exists let].include?(inner.form)
            return unless inner.form == :call

            found = resolve(inner.value.to_s, @root, Printer::ROOT) or return
            refuse_hidden(found)
            refusals(found).each do |helper, condition|
              name = fresh("refusal")
              add("#{name} == #{around(branch, :exists, {}) { |locals| "#{helper}(#{arguments(inner, Printer::ROOT, locals)})" }}")
              @probes << [condition, name]
            end
            parts(branch, inner, found)
            ensures(branch, inner, found)
          end

          # The branch with \A or \E for each of its names, and the text of the block in the place of the action.
          def around(expression, quantifier, locals, &inner)
            case expression.form
            when :exists
              name, with = @printer.bind(expression.value.to_s, locals)
              "#{quantifier == :all ? "\\A" : "\\E"} #{name} \\in #{write(expression.parts.fetch(0), Printer::ROOT, locals)} : #{around(expression.parts.fetch(1), quantifier, with, &inner)}"
            when :let then lets([expression], Printer::ROOT, locals) { |with| around(expression.parts.fetch(0), quantifier, with, &inner) }
            else "(#{yield locals})"
            end
          end

          def arguments(call, scope, locals) = call.parts.map { |part| write(part, scope, locals) }.join(", ")

          # LET … IN, with the text of the block inside.
          def lets(found, scope, locals)
            inner = locals
            written = found.flat_map(&:definitions).map do |definition|
              name, inner = @printer.bind(definition.name, inner)
              parameters = inner
              names = definition.parameters.map { |parameter| @printer.bind(parameter, parameters).tap { |_, with| parameters = with }.first }
              "#{name}#{"(#{names.join(", ")})" unless names.empty?} == #{write(definition.body, scope, parameters)}"
            end
            return yield(locals) if written.empty?

            "LET #{written.join("\n      ")}\n  IN #{yield inner}"
          end

          # A definition of this module with the parameters of `found`: its LETs, and the text of the block inside them.
          def helper(found, &inner)
            locals = {} #: Printer::locals # escape: Steep has to be told what an empty hash is for.
            names = found.definition.parameters.map { |parameter| @printer.bind(parameter, locals).tap { |_, with| locals = with }.first }
            name = fresh("at")
            lets, = split(found.definition.body)
            add("#{name}#{"(#{names.join(", ")})" unless names.empty?} ==\n  #{lets(lets, found.scope, locals, &inner)}")
            name
          end

          # The LETs around a body, and the parts of its /\.
          def split(body)
            lets = [] #: Array[Spec::Expression] # escape: Steep has to be told what an empty list is for.
            while body.form == :let
              lets << body
              body = body.parts.fetch(0)
            end
            [lets, flat(body, "/\\")]
          end

          def conditions(atoms, found, locals) = atoms.reject { |atom| step?(atom, found) }.map { |atom| "(#{write(atom, found.scope, locals)})" }
          def all_of(texts) = texts.empty? ? "TRUE" : texts.join(" /\\ ")

          # For each condition with a label in `found`, directly or in a definition that it calls: a definition that is true when the conditions
          # before it hold and it doesn't, and the condition.
          def refusals(found)
            @refusals[[found.unit.name, found.definition.name, found.scope.prefix]] ||= begin
              _, atoms = split(found.definition.body)
              all = [] #: Array[refusal] # escape: Steep has to be told what an empty list is for.
              atoms.each_with_index do |atom, at|
                # A label around a call, credit_ok:: Credit_allowed(…), refuses where a condition inside it does: those are named.
                call = bare(atom)
                callee = called(call, found) if call.form == :call
                inside = callee ? refusals(callee) : [] #: Array[refusal] # escape: Steep has to be told what an empty list is for.
                if inside.any?
                  inside.each do |inner, condition|
                    all << [helper(found) { |locals| all_of([*conditions(atoms.first(at), found, locals), "#{inner}(#{arguments(call, found.scope, locals)})"]) }, condition]
                  end
                elsif atom.form == :label
                  all << [helper(found) { |locals| all_of([*conditions(atoms.first(at), found, locals), "~(#{write(atom.parts.fetch(0), found.scope, locals)})"]) },
                          Condition.new(label: atom.value.to_s, definition: found.definition.name, unit: found.unit.name, line: atom.line)]
                end
                note_unprobed(atom, found) if inside.empty?
              end
              all
            end
          end

          # What a condition is, without a label around it.
          def bare(atom)
            atom = atom.parts.fetch(0) while atom.form == :label
            atom
          end

          # The forms of a part that Checks reads, and no other (#472): X_allowed(…) as a condition of its own in the action's /\ list, with or
          # without a label, and X_after(…) as a LET without parameters around that list, or as the next value of a variable in it. Any other use
          # of a part, X_allowed, X_after or X_ensures, in the action or in what it calls, is no answer: Checks would leave it out, and pnk
          # spec would pass.
          def refuse_hidden(found)
            lets, atoms = split(found.definition.body)
            read = Set.new.compare_by_identity
            atoms.each do |atom|
              call = bare(atom)
              read << call if part?(call, found, "_allowed")
              value = atom.parts.last if atom.form == :operator && atom.value == "=" && atom.parts.first&.form == :primed
              read << value if value && part?(value, found, "_after")
            end
            lets.flat_map(&:definitions).each { |one| read << one.body if one.parameters.empty? && part?(one.body, found, "_after") }
            hidden(found.definition.body, found, read, "in #{found.definition.name}", Set.new)
          end

          # Whether an expression is a call of X_allowed, X_after or X_ensures, with `kind` one of those, of a part that the spec has.
          def part?(expression, found, kind = nil)
            return false unless expression.form == :call

            name = expression.value.to_s
            kinds = kind ? [kind] : %w[_allowed _after _ensures]
            kinds.any? { |one| name.end_with?(one) } && !called(expression, found).nil?
          end

          def hidden(expression, found, read, where, seen)
            if part?(expression, found) && !read.include?(expression)
              raise NoAnswer.new("#{File.join(@folder, found.unit.name)}.tla:#{expression.line}: #{expression.value} is #{where}, where pnk spec doesn't check it as a part of a flow. " \
                                 "It checks a part only as a condition of its own in the action's /\\ list, with its X_after in a LET or as the next value of a variable.",
                                 "write it as /\\ #{expression.value}(before, …) in the action itself, with a LET such as state_1 == #{expression.value.to_s.sub(/_\w+\z/, "_after")}(before, …), " \
                                 "as pnk export tla does.")
            end
            inside = case expression.form
                     when :let then "inside a LET"
                     when :if, :case then "inside #{expression.form.to_s.upcase}"
                     when :exists, :all then "inside #{expression.form == :all ? "\\A" : "\\E"}"
                     when :operator then %w[/\\ =].include?(expression.value) ? where : "inside #{expression.value}"
                     else where
                     end
            [*expression.parts, *expression.definitions.map(&:body)].each { |one| hidden(one, found, read, inside, seen) }
            return unless expression.form == :call

            callee = called(expression, found) or return
            return unless seen.add?([callee.unit.name, callee.definition.name, callee.scope.prefix])

            hidden(callee.definition.body, callee, Set.new.compare_by_identity, "inside the definition #{callee.definition.name}", seen)
          end

          # A label that isn't a part of a /\ list, such as one inside \/ or IF, gets no probe. It is named, so that it never passes for one
          # that refused.
          def note_unprobed(atom, found)
            nodes(atom).drop(atom.form == :label ? 1 : 0).select { |node| node.form == :label }.each do |node|
              @unprobed |= [Condition.new(label: node.value.to_s, definition: found.definition.name, unit: found.unit.name, line: node.line)]
            end
          end

          # The definition that a call in `found` means, unless it is one of its LETs.
          def called(call, found)
            local = split(found.definition.body).first.flat_map(&:definitions).any? { |one| one.name == call.value }
            resolve(call.value.to_s, found.unit, found.scope) unless local
          end

          # Each part of a flow, X_allowed(before, …) with X_after: when it is allowed, its X_ensures holds of the state after it, and so do the
          # rules of the spec's own file that read that state.
          def parts(branch, inner, found)
            _, atoms = split(found.definition.body)
            states = @root.variables.keys.to_h { |variable| [variable, nil] } #: Hash[String, Spec::Expression?] # escape: nil until a part changes it.
            atoms.each_with_index do |wrapped, at|
              atom = bare(wrapped)
              next unless atom.form == :call && atom.value.to_s.end_with?("_allowed") && called(atom, found)

              base = atom.value.to_s.delete_suffix("_allowed")
              after = resolve("#{base}_after", found.unit, found.scope)
              before = atom.parts.first or next
              variable = variable_of(before, found)
              # A read has no X_after, and leaves the state as it was.
              after_call = after ? made(:call, "#{base}_after", atom.parts, atom.line) : before
              if (ensures = resolve("#{base}_ensures", found.unit, found.scope))
                check_ensures_arity(ensures, after, atom)
                part_check(branch, inner, found, atoms.first(at + 1), Call.new(action: inner.value.to_s, check: "#{base}_ensures", part: base)) do |locals|
                  write(made(:call, "#{base}_ensures", [before, after_call, *atom.parts.drop(1)], atom.line), found.scope, locals)
                end
              end
              next unless after

              states[variable] = after_call
              @rules.each do |rule|
                next unless reads(rule).include?(variable)

                part_check(branch, inner, found, atoms.first(at + 1), Call.new(action: inner.value.to_s, check: rule, part: base)) do |locals|
                  "#{state_instance}(#{states.map { |name, state| state.nil? ? name : write(state, found.scope, locals) }.join(", ")})!#{rule}"
                end
              end
            end
          end

          def part_check(branch, inner, found, atoms, call)
            at = helper(found) { |locals| "(#{all_of(conditions(atoms, found, locals))}) => (#{yield locals})" }
            name = fresh("call")
            add("#{name} == #{guard}#{around(branch, :all, {}) { |locals| "#{at}(#{arguments(inner, Printer::ROOT, locals)})" }}")
            @calls[name] = call
          end

          def check_ensures_arity(ensures, after, atom)
            return if ensures.definition.parameters.size == atom.parts.size + 1 && (after.nil? || after.definition.parameters.size == atom.parts.size)

            raise NoAnswer.new("#{ensures.unit.name}.tla:#{ensures.definition.line}: #{ensures.definition.name} doesn't take the state before, the state after and the values " \
                               "of #{atom.value}, so Pinky can't check it on each part of a flow.",
                               "give it the parameters of #{atom.value}, with the state after as the second one.")
          end

          # The variable of the spec whose state a part starts from: a variable, or a LET that is the state after an earlier part.
          def variable_of(before, found)
            if before.form == :variable
              written = write(before, found.scope, {})
              return written if @root.variables.key?(written)
            elsif before.form == :call
              lets, = split(found.definition.body)
              let = lets.flat_map(&:definitions).find { |one| one.name == before.value && one.parameters.empty? }
              if let
                body = bare(let.body)
                return variable_of(body.parts.first || body, found) if body.form == :call
              end
            end
            raise NoAnswer.new("#{found.unit.name}.tla:#{before.line}: Pinky can't tell which variable the part that starts from here changes.",
                               "give it a variable, or a LET that is the state after an earlier part, as pnk export tla writes it.")
          end

          # The spec's own module with other states in the place of its variables.
          def state_instance
            @state_instance ||= "#{@prefix}state".tap do |name|
              names = @root.variables.keys.map { |variable| "#{@prefix}#{variable}" }
              add("#{name}(#{names.join(", ")}) == INSTANCE #{@root.name} WITH #{@root.variables.keys.zip(names).map { |one, other| "#{one} <- #{other}" }.join(", ")}")
            end
          end

          # The action's own X_ensures, for every call that it accepts: also one that changes nothing, which no step shows. So is that of another
          # module's action that it takes whole, such as Passes!Cancel in Passes_Cancel == Passes!Cancel(pass_id) /\ UNCHANGED sailing.
          def ensures(branch, inner, found)
            action = inner.value.to_s
            _, atoms = split(found.definition.body)
            all = [] #: Array[[String, Found, Spec::Expression?, Found]] # escape: Steep has to be told what an empty list is for.
            atoms.each do |wrapped|
              atom = bare(wrapped)
              next unless atom.form == :call && (callee = called(atom, found)) && !changed(callee.definition, callee.unit, callee.scope, Set.new).empty?

              name = "#{atom.value}_ensures"
              resolve(name, found.unit, found.scope)&.then { |ensures| all << [name, ensures, atom, callee] }
            end
            own = own_ensures(action, found)
            all.unshift([own.first, own.last, nil, found]) if own && all.none? { |one| one[1].definition.equal?(own.last.definition) }
            all.each do |label, ensures, atom, acting|
              states = states(ensures, (atom || inner).parts.size, acting)
              at = helper(found) do |locals|
                values = atom ? atom.parts.map { |part| write(part, found.scope, locals) } : found.definition.parameters.map { |name| locals.fetch(name) }
                given = [*states, *by_name(ensures, (atom ? acting : found).definition.parameters, values)]
                "~ENABLED ((#{write(itself(found), found.scope, locals)}) /\\ ~(#{write(made(:call, ensures.definition.name, [], 0), ensures.scope, {})}(#{given.join(", ")})))"
              end
              name = fresh("call")
              add("#{name} == #{guard}#{around(branch, :all, {}) { |locals| "#{at}(#{arguments(inner, Printer::ROOT, locals)})" }}")
              @calls[name] = Call.new(action:, check: label, part: nil)
            end
          end

          # Action_ensures beside the action. Another module's action can't be written out here when that module has a spec (TLA::Connection), so
          # its _ensures is always beside it.
          def own_ensures(action, found)
            name = "#{action}_ensures"
            resolve(name, found.unit, found.scope)&.then { |ensures| [name, ensures] }
          end

          # The values of the action for the parameters of its _ensures after the states: by their names, when it has them all, or else in their
          # order. The export writes a flow's ids first.
          def by_name(ensures, parameters, values)
            named = parameters.zip(values).to_h
            rest = ensures.definition.parameters.last(values.size)
            rest.all? { |name| named.key?(name) } ? rest.map { |name| named.fetch(name).to_s } : values
          end

          # A call of the definition with its own parameters.
          def itself(found) = made(:call, found.definition.name, found.definition.parameters.map { |name| made(:parameter, name, [], 0) }, found.definition.line)

          # The states that an X_ensures takes before the values of X: the one before and the one after of each variable that X changes,
          # by their names, such as sailing_before and sailing_after. Or the one variable that X changes, as before and after.
          def states(ensures, given, found)
            names = ensures.definition.parameters.first([ensures.definition.parameters.size - given, 0].max)
            pairs = names.each_slice(2).map { |pair| pair.map { |one| one[/\A(\w+)_(?:before|after)\z/, 1] } }
            if names.size.even? && names.any? && pairs.all? { |one, other| one && one == other && ensures.unit.variables.key?(one) } &&
               names.each_slice(2).all? { |one, other| one.to_s.end_with?("_before") && other.to_s.end_with?("_after") }
              return pairs.flat_map { |variable, _| @printer.declared(variable.to_s, ensures.scope).then { |written| [written, "(#{written})'"] } }
            end

            changed = changed(found.definition, found.unit, found.scope, Set.new)
            return [changed.first, "(#{changed.first})'"] if names.size == 2 && changed.one?

            raise NoAnswer.new("#{ensures.unit.name}.tla:#{ensures.definition.line}: Pinky can't tell which states #{ensures.definition.name} is about.",
                               "give it the state before and the state after of the variable that the action changes, then its values, as pnk export tla writes it.")
          end

          # The variables that a definition gives a next value, as the spec names them.
          def changed(definition, unit, scope, seen)
            return [] unless seen.add?(definition)

            nodes(definition.body).flat_map do |node|
              if node.form == :primed then [@printer.declared(node.value.to_s, scope)]
              elsif node.form == :call && (callee = resolve(node.value.to_s, unit, scope)) then changed(callee.definition, callee.unit, callee.scope, seen)
              else []
              end
            end.uniq
          end

          # Whether an expression says something of the next state, also in a definition that it calls.
          def step?(expression, found) = nodes(expression).any? do |node|
            %i[primed unchanged].include?(node.form) || (node.form == :call && (callee = called(node, found)) && !changed(callee.definition, callee.unit, callee.scope, Set.new).empty?)
          end

          # The variables of the spec that a rule reads, directly or in what it calls.
          def reads(rule)
            @reads[rule] ||= resolve(rule, @root, Printer::ROOT).then { |found| found ? read(found.definition, found.unit, found.scope, Set.new) : [] }
          end

          def read(definition, unit, scope, seen)
            return [] unless seen.add?(definition)

            nodes(definition.body).flat_map do |node|
              if node.form == :variable then [@printer.declared(node.value.to_s, scope)]
              elsif node.form == :call && (callee = resolve(node.value.to_s, unit, scope)) then read(callee.definition, callee.unit, callee.scope, seen)
              else []
              end
            end.uniq
          end

          def nodes(expression) = [expression, *[*expression.parts, *expression.definitions.map(&:body)].flat_map { |one| nodes(one) }]

          # The definition that a name means in a module, through an INSTANCE with a name, or in what it EXTENDS or uses without one.
          def resolve(name, unit, scope)
            first, rest = name.split("!", 2)
            seen(unit, scope).each do |other, within|
              if rest
                instance = other.instances.find { |one| one.name == first } or next
                used = @spec.modules[instance.of] or next
                return resolve(rest.to_s, used, Printer::Scope.new(prefix: "#{within.prefix}#{first}!", with: instance.with, outer: within))
              end
              own = other.definitions.find { |one| one.name == name } and return Found.new(definition: own, unit: other, scope: within)
            end
            nil
          end

          # A module with those whose names it sees without a prefix, each with how the spec sees its expressions.
          def seen(unit, scope)
            extended = unit.extends.filter_map { |name| @spec.modules[name] }.flat_map { |other| seen(other, scope) }
            used = unit.instances.reject(&:name).flat_map do |instance|
              other = @spec.modules[instance.of]
              other ? seen(other, Printer::Scope.new(prefix: scope.prefix, with: instance.with, outer: scope)) : []
            end
            [[unit, scope], *extended, *used]
          end

          def made(form, value, parts, line) = Spec::Expression.new(form:, value:, parts:, definitions: [], line:)

          # Each probe is an action that changes nothing, and Next has them too.
          def refusals_line
            return if @probes.empty?

            variables = "<<#{@root.variables.keys.join(", ")}>>"
            @probes.map! do |condition, refusal|
              probe = fresh("probe")
              add("#{probe} == #{@bound ? "TLCGet(\"level\") < #{@bound} /\\ " : ""}#{refusal} /\\ UNCHANGED #{variables}#{" /\\ ENABLED Next" if @deadlock}")
              [condition, probe]
            end
            add("#{@prefix}next == Next \\/ #{@probes.map(&:last).join(" \\/ ")}")
          end
        end
      end
    end
  end
end
