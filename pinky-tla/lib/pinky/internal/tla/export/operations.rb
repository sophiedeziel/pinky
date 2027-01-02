# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # Writes the operations. One that is a part of a flow is written as definitions that take the state they start from, so
        # that a flow can put them together (RFC 0016, "Flows"). So is one with an effect that couldn't be followed.
        class Operations
          # One value that couldn't be followed: the parameter that stands for it, and the set that it is in. `size` says how many
          # values the set has, as in Actions::Take.
          Open = Data.define(:parameter, :set, :size)

          # What an operation answers, as a definition, and what stands for it when it couldn't be followed.
          Answer = Data.define(:definition, :open)

          # A condition of a call: the label that refuses, and the sentence of the app, if any.
          Condition = Data.define(:label, :text, :sentence) do
            # @implements Condition

            def initialize(label:, text:, sentence: nil) = super
          end

          # The definitions of an operation, by their names. `after` takes the parameters of `opens` last, and `keeps` says that
          # what they stand for keeps the rules about them. `answers` has an Answer for each one that a later part takes.
          Parts = Data.define(:operation, :allowed, :after, :opens, :keeps, :answers)

          # An operation's own names, in its definitions: its id, and each input.
          Inside = Data.define(:names, :before, :id, :inputs) do
            # @implements Inside

            def all = [id, *inputs.values]
          end
          private_constant :Inside

          def initialize(scope, records)
            @scope = scope
            @records = records
            @parts = {}
            @effects = {}
          end

          # Whether it is written as definitions for flows.
          def apart?(operation) = @scope.slice.links.key?(operation) || effect(operation).after.values.any? { |tree| open?(tree) }

          # The definitions of an operation, written the first time that they are asked for.
          def parts(operation)
            answers = (@scope.slice.links[operation]&.answers || []) - [operation.id_name]
            @parts[operation] ||= @scope.used_for(operation)&.parts(operation, Names.short(operation), answers) || write_parts(operation)
          end

          # The body of an action that changes `kind` by itself, with the names of its id and its inputs.
          def whole(operation, kind)
            inside = inside(operation)
            conditions = @scope.limits(operation.input.fields, inside.inputs) + guards(operation, inside, kind.variable)
            action = Formula.list("/\\", Operations.labelled(conditions))
            [inside.all, [*(action unless action.empty?), Formula.lines("/\\", ["#{kind.variable}' = #{after(operation, inside, kind.variable, Hash.new)}"])].join("\n")]
          end

          # The postconditions, about the states before and after a call.
          def write_ensures(operation)
            return if operation.postconditions.empty?

            inside = inside(operation)
            after = inside.names.take("after")
            kind = operation.aggregate
            states = { "before" => inside.before, "after" => after }
            states.delete("before") if operation.verb == :creates
            subjects = states.keys.map { |owner| Subject.state(owner, kind) }
            formula = Formula.new(@scope.numbers)
            subjects.each { |subject| formula.give(subject) { |field| "#{states.fetch(subject.owner)}[#{inside.id}].#{field}" } }
            input = Subject.input(operation.input)
            formula.give(input) { |field| inside.inputs.fetch(field) }
            body = @scope.rules(@scope.code.postconditions(operation), [*subjects, input], formula, "a postcondition of #{operation}")
            @scope.define(@scope.names.take("#{@scope.called(operation)}_ensures"), [inside.before, after, *inside.all], body)
          end

          # What to try an input with: what the code asks of it alone, and a value that every guard can say yes to.
          def hints(operation, field)
            effect = effect(operation)
            guards = @scope.code.guards(operation).to_h { |guard, found| ["#{operation}: #{guard.sentence.inspect}", found.tree] }
            trees = guards.values + effect.after.values + effect.answers.values
            examples = [*@scope.code.passing(operation)&.last&.fetch(field.name), *(reached(operation, field, guards.values) if field.type == Integer)]
            Values::Hints.new(at: Values.about(trees, "input", field), examples:,
                              judges: Values.judges(guards, "input", field))
          end

          # The numbers that a new record has in the fields that these guards compare this input with, such as the amount that pays
          # for an order that was just opened (RFC 0016, "The values to try").
          def reached(operation, field, guards)
            asked = guards.flat_map { |tree| Tree.conditions(tree) }.filter_map { |one| Formula.unknowns(one) if one.is_a?(Prover::Term::Application) }
            beside = asked.select { |names| names.include?(:"input #{field.name}") }.flatten.uniq
            creators = @scope.slice.flows.flat_map { |flow| flow.parts.map(&:operation) } | @scope.slice.operations.map(&:operation)
            creators.select { |one| one.verb == :creates && one.aggregate == operation.aggregate }.flat_map do |creator|
              @scope.code.created(creator).select { |name, _| beside.include?(:"before #{name}") }.values
            end.uniq
          end

          # Conditions with their labels, no two of them the same.
          def self.labelled(conditions)
            labels = Names.new(Names::WORDS)
            conditions.map { |one| [Formula.hang("#{labels.take(one.label)}:: ", one.text), one.sentence] }
          end

          # The declaration of what an operation answers as `name`, or nil for its status.
          def self.answer(operation, name)
            return operation.id_field if name == operation.id_name

            operation.answers.fetch(name) || (operation.verb == :reads ? [operation.aggregate] : operation.emits).flat_map(&:fields).find { |field| field.name == name }
          end

          private

          def open?(tree) = Tree.leaves(tree).any?(Unfollowed)

          def inside(operation)
            names = @scope.names.inside
            before = names.take("before")
            Inside.new(names:, before:, id: names.take(operation.id_name.name), inputs: operation.input.fields.to_h { |field| [field.name, names.take(field.name.name)] })
          end

          # What the operation does, as far as TLA+ can say it. Only the answers that a later part of a flow takes are looked at.
          def effect(operation)
            @effects[operation] ||= begin
              found = @scope.code.effect(operation)
              say = lambda do |trees, what|
                trees.to_h { |name, tree| [name, @scope.sayable(tree, Code.subjects(operation), "what #{operation} #{what}", @scope.code.place(operation), name)] }
              end
              taken = @scope.slice.links[operation]&.answers || []
              Code::Effect.new(after: say.call(found.after, "does to"), answers: say.call(found.answers.slice(*taken), "answers as"))
            end
          end

          def formula(operation, inside, from)
            Code.subjects(operation).each_with_object(Formula.new(@scope.numbers)) do |subject, formula|
              formula.give(subject) { |name| subject.aggregate ? "#{from}[#{inside.id}].#{name}" : inside.inputs.fetch(name) }
            end
          end

          # In the order in which a call is judged: whether its aggregate exists, the status, then the guards that the app wrote.
          def guards(operation, inside, from)
            formula = formula(operation, inside, from)
            written = @scope.code.guards(operation).map do |guard, found|
              tree = @scope.sayable(found.tree, Code.subjects(operation), "the guard #{guard.sentence.inspect} of #{operation}", @scope.code.place(guard))
              Condition.new(label: guard.refusal.name, text: formula.truth(tree), sentence: guard.sentence)
            end
            return written if operation.verb == :creates

            [Condition.new(label: "not_found", text: "#{inside.id} \\in DOMAIN #{from}"), status(operation, "#{from}[#{inside.id}]"), *written].compact
          end

          def status(operation, record)
            machine = operation.aggregate.machine or return
            return unless operation.verb == :changes

            allowed = Code.statuses(operation).compact.map { |status| Formula.status(status) }.join(", ")
            Condition.new(label: machine.refusal_for(operation.emits.fetch(0)).first.name, text: "#{record}.#{machine.name} \\in {#{allowed}}")
          end

          # The state after, as one expression. `opens` has what is written for each field that couldn't be followed.
          def after(operation, inside, from, opens)
            formula = formula(operation, inside, from)
            fields = effect(operation).after.to_h { |field, tree| [field, formula.value(tree, opens[field]&.parameter)] }
            return Formula.hang("#{from} @@ (#{inside.id} :> ", "#{listed("[", fields.map { |field, text| ["#{field} |-> ", text] }, "]")})") if operation.verb == :creates

            changed = fields.reject { |field, text| text == "#{from}[#{inside.id}].#{field}" }
            changed.empty? ? from : listed("[#{from} EXCEPT ", changed.map { |field, text| ["![#{inside.id}].#{field} = ", text] }, "]")
          end

          # On one line, or one line for each part.
          def listed(start, parts, stop)
            line = parts.map(&:join).join(", ")
            line = parts.map { |head, text| Formula.hang(head, text) }.join(",\n") if line.include?("\n") || line.size > 80
            Formula.hang(start, line) + stop
          end

          def write_parts(operation)
            name = @scope.called(operation)
            inside = inside(operation)
            given = [inside.before, *inside.all]
            conditions = answered(operation, inside) + guards(operation, inside, inside.before)
            body = conditions.empty? ? "TRUE" : Formula.list("/\\", Operations.labelled(conditions))
            allowed = @scope.define(@scope.names.take("#{name}_allowed"), given, body)
            effect = effect(operation)
            answers = effect.answers.to_h do |answer, tree|
              open = opening(operation, inside, answer, "answer_#{answer}", tree) if open?(tree)
              text = formula(operation, inside, inside.before).value(tree, open&.parameter)
              [answer, Answer.new(definition: @scope.define(@scope.names.take("#{name}_#{answer}"), given + [open&.parameter].compact, text), open:)]
            end
            return Parts.new(operation:, allowed:, after: nil, opens: [], keeps: nil, answers:) if operation.verb == :reads

            opens = effect.after.select { |_, tree| open?(tree) }.to_h { |field, tree| [field, opening(operation, inside, field, field.name, tree)] }
            after = @scope.define(@scope.names.take("#{name}_after"), [*given, *opens.values.map(&:parameter)], after(operation, inside, inside.before, opens))
            Parts.new(operation:, allowed:, after:, opens: opens.values, keeps: (write_keeps(operation, inside, opens) if opens.any?), answers:)
          end

          # What an earlier part answered is judged by the part that takes it, the id first (RFC 0016, "Flows").
          def answered(operation, inside)
            taken = @scope.slice.links[operation]&.answered || []
            kind = @scope.kinds.fetch(operation.aggregate)
            limits = @scope.limits(operation.input.fields.select { |field| taken.include?(field.name) }, inside.inputs)
            limits.unshift(Condition.new(label: "invalid_input", text: "#{inside.id} \\in #{kind.ids} \\cup #{kind.elsewhere}")) if taken.include?(operation.id_name)
            limits
          end

          # `Board_any_aboard == NotFollowed("app/…:12", …)`: any value that the field may have.
          def opening(operation, inside, name, called, tree)
            gap = Tree.leaves(tree).grep(Unfollowed).fetch(0)
            set, size = write_any(operation, name, called, gap.where)
            Open.new(parameter: inside.names.take("any_#{called}"), set:, size:)
          end

          # The definition of the set, and how many values it has.
          def write_any(operation, name, called, where)
            machine = operation.aggregate.machine
            values, size = if called != name.name && (answer = Operations.answer(operation, name))
                             any_answer(operation, name, answer).then { |set| [set, (set unless set == "AnyId_given")] }
                           elsif (field = operation.aggregate.fields.find { |one| one.name == name })
                             [@records.values(operation.aggregate, field), @records.constant(operation.aggregate, field)]
                           else
                             statuses = (machine || raise(ArgumentError, "#{operation} has no #{name}")).statuses
                             [Records.statuses(machine), statuses.size]
                           end
            [@scope.define(@scope.names.take("#{@scope.called(operation)}_any_#{called}"), [], "#{Formula.not_followed(where)}, #{values})"), size]
          end

          # Any value that an answer may have: of its type, as its declaration has no limits that a call looks at.
          def any_answer(operation, name, field)
            return "AnyId_given" if field.type == Id && @scope.plain!

            @scope.constant("#{@scope.called(operation)}_answer_#{name}", field.with(min: nil, max: nil), Values::NONE)
          end

          # What stands for a value that couldn't be followed keeps the rules that read that value, where it wasn't followed. Any
          # other rule isn't asked here: one that the code breaks has to show, and not to take the call away.
          def write_keeps(operation, inside, opens)
            kind = operation.aggregate
            after = inside.names.take("after")
            formula = formula(operation, inside, inside.before)
            effect = effect(operation).after
            parts = kind.invariants.filter_map do |rule|
              tree = @scope.code.invariants(kind).fetch(rule).tree
              read = opens.keys.select { |field| Records.reads?(tree, field, kind.machine&.name) }
              next if read.empty?

              kept = Asked.new(text: @records.rule(kind, rule, "#{after}[#{inside.id}]"))
              where = read.map { |field| Tree.map(effect.fetch(field)) { |leaf| leaf.is_a?(Unfollowed) ? kept : true } }.uniq
              where.map { |one| [formula.truth(one), rule.sentence] }
            end.flatten(1)
            @scope.define(@scope.names.take("#{@scope.called(operation)}_keeps"), [inside.before, after, *inside.all], Formula.list("/\\", parts)) if parts.any?
          end
        end
      end
    end
  end
end
