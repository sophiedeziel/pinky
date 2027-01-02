# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # Writes what can be called: an action for each operation and each flow, and its branch of `Operations` or
        # `Environment`. An operation that is written apart is put together as a flow of one part.
        class Actions
          # A branch: the action, and each value that it takes with its set. `size` says how many a set has: a constant's
          # name, an aggregate, a number, or nil for the ids of any kind. `opens` are the values that the action takes inside its
          # body, with \E: what couldn't be followed, and what a flow leaves open. They aren't in the branch, and they count as much.
          Branch = Data.define(:action, :takes, :opens)
          Take = Data.define(:parameter, :set, :size)

          def initialize(scope, operations)
            @scope = scope
            @operations = operations
          end

          def operation(operation)
            name = @scope.name_for(operation)
            fields = operation.verb == :creates ? operation.input.fields : [operation.id_field, *operation.input.fields]
            if @operations.apart?(operation)
              takes = fields.to_h { |field| [field.name, Slice::Given.new(name: field.name)] }
              return Assembly.new(@scope, @operations, name, fields, [Assembly::Taking.new(part: Internal::Part.new(operation:, renames: Hash.new), takes:)]).write
            end

            kind = @scope.kinds.fetch(operation.aggregate)
            parameters, body = @operations.whole(operation, kind)
            others = @scope.kinds.values - [kind]
            body += "\n#{Formula.lines("/\\", [Records.unchanged(others)])}" if others.any?
            @scope.define(name, parameters, body)
            set = operation.verb == :creates ? "#{kind.ids} \\ DOMAIN #{kind.variable}" : kind.given
            id = Take.new(parameter: parameters.fetch(0), set:, size: kind.aggregate)
            inputs = operation.input.fields.each_with_index.map { |field, at| Actions.take(@scope, name, field, parameters.fetch(at + 1), @operations.hints(operation, field)) }
            Branch.new(action: name, takes: [id, *inputs], opens: [])
          end

          def flow(found)
            flow = found.flow
            name = @scope.name_for(flow)
            parts = flow.parts.each_with_index.map { |part, at| Assembly::Taking.new(part:, takes: found.parts.fetch(at).takes) }
            assembly = Assembly.new(@scope, @operations, name, flow.plan.input.fields, parts)
            branch = assembly.write
            return branch if flow.postconditions.empty?

            if @scope.slice.whole?(found)
              ensures(flow, name, branch, assembly)
            else
              @scope.remark("#{flow} has postconditions about records that this spec doesn't have. They aren't here.")
            end
            branch
          end

          # What a branch takes for an input.
          def self.take(scope, action, field, parameter, hints)
            return Take.new(parameter:, set: scope.given(field), size: field.kind) if field.type == Id

            scope.constant("#{action}_#{field.name}", field, hints).then { |constant| Take.new(parameter:, set: constant, size: constant) }
          end

          private

          # `BoardWithPass_ensures(sailing_before, sailing_after, …)`: the variables before and after the whole flow, then its
          # ids and its inputs, by their names in the flow.
          def ensures(flow, action, branch, assembly)
            ids = assembly.ids
            splits = assembly.split
            names = @scope.names.inside
            seen = flow.parts.reverse.to_h { |part| [part.aggregate_name, part.operation] }
            variables = seen.values.map { |operation| @scope.kinds.fetch(operation.aggregate).variable }.uniq.sort
            states = variables.to_h { |variable| [variable, [names.take("#{variable}_before"), names.take("#{variable}_after")]] }
            given = (ids.values + branch.takes.map(&:parameter)).uniq.to_h { |name| [name, names.take(name)] }
            formula = Formula.new(@scope.numbers)
            shown = seen.except(*splits).to_h do |name, operation|
              [name, Code::Seen.new(kind: operation.aggregate, before: ("#{name} before" unless assembly.created?(name)), after: "#{name} after")]
            end
            subjects = shown.values.flat_map(&:states)
            shown.each do |name, one|
              before, after = states.fetch(@scope.kinds.fetch(one.kind).variable)
              id = given.fetch(ids.fetch(name))
              one.states.each { |subject| formula.give(subject) { |field| "#{subject.owner == one.before ? before : after}[#{id}].#{field}" } }
            end
            input = Subject.input(flow.plan.input)
            formula.give(input) { |field| given.fetch(assembly.given.fetch(field)) }
            followed = @scope.code.flow_postconditions(flow, shown, splits)
            @scope.define(@scope.names.take("#{action}_ensures"), [*states.values.flatten, *given.values], @scope.rules(followed, [*subjects, input], formula, "a postcondition of #{flow}"))
          end
        end

        # One flow, put together from the definitions of its parts. Each part starts from the state that the one before it left.
        # A part whose aggregate the spec doesn't have is left out, and what it answers can be anything (RFC 0016, "Flows").
        class Assembly
          Played = Data.define(:part, :definitions, :arguments)
          private_constant :Played

          # A part, with where each value it takes comes from.
          Taking = Data.define(:part, :takes) do
            # @implements Taking

            def operation = part.operation
          end

          # `parts` are the Takings of the flow.
          def initialize(scope, operations, name, fields, parts)
            @scope = scope
            @operations = operations
            @name = name
            @fields = fields
            @parts = parts
            @names = scope.names.inside
            @given = {}
            @lets = []
            @opens = []
            @inner = []
            @conditions = []
            @answers = {}
            @played = {}
            @new_ids = {}
            @ids = {}
            @split = []
            @handed_on = []
            @unsure = []
            @states = scope.kinds.transform_values(&:variable)
            @counts = Hash.new(0)
          end

          # What each input of the flow is called, by its name in Ruby, and the id of each aggregate, by the name that the flow's
          # rules know it by. A name in `split` may stand for two of them.
          attr_reader :given, :ids, :split

          # Whether the flow itself creates the aggregate that its rules know by this name, under whatever name it did.
          def created?(name) = @new_ids.value?(ids.fetch(name)) || @handed_on.include?(ids.fetch(name))

          # Writes the action, and gives its branch.
          def write
            here = @parts.each_index.select { |at| @scope.slice.holds?(operation(at).aggregate) }
            needed = here.flat_map { |at| @parts.fetch(at).takes.values.grep(Slice::Given).map(&:name) }
            fields = @fields.select { |field| needed.include?(field.name) }
            fields.each { |field| @given[field.name] = @names.take(field.name.name) }
            @new_ids = here.select { |at| operation(at).verb == :creates }.to_h { |at| [at, @names.take(@parts.fetch(at).part.id_name.name)] }
            here.each { |at| play(at) }
            left_out = @parts.each_index.to_a - here
            comment = Formula.comment("Its parts that aren't here: #{left_out.map { |at| operation(at) }.join(", ")}. What they answer is left open.") if left_out.any?
            @scope.define(@name, [*@new_ids.values, *@given.values], body(@scope.limits(fields, @given)), comment: comment || [])
            all = here.group_by { |at| @parts.fetch(at).part.aggregate_name }.transform_values { |same| same.map { |at| @played.fetch(at).arguments.fetch(1) }.uniq }
            @ids = all.transform_values(&:first)
            @split = all.select { |_, names| names.size > 1 || names.intersect?(@unsure) }.keys
            Actions::Branch.new(action: @name, takes: created + fields.map { |field| taken(field, here) }, opens: @inner)
          end

          private

          def operation(at) = @parts.fetch(at).operation

          def play(at)
            part = @parts.fetch(at).part
            takes = @parts.fetch(at).takes
            operation = part.operation
            definitions = @operations.parts(operation)
            values = takes.to_h { |name, source| [name, value(part, name, source)] }
            id = @new_ids[at] || values.fetch(operation.id_name)
            state = @states.fetch(operation.aggregate)
            arguments = [state, id, *operation.input.fields.map { |field| values.fetch(field.name) }]
            @played[at] = Played.new(part:, definitions:, arguments:)
            @conditions << "#{definitions.allowed}(#{arguments.join(", ")})"
            return if operation.verb == :reads

            opens = definitions.opens.map { |open| open(open) }
            variable = @scope.kinds.fetch(operation.aggregate).variable
            after = @names.take("#{variable}_#{@counts[variable] += 1}")
            @lets << "#{after} == #{definitions.after}(#{[*arguments, *opens].join(", ")})"
            @conditions << "#{definitions.keeps}(#{[state, after, *arguments.drop(1)].join(", ")})" if definitions.keeps
            @states[operation.aggregate] = after
          end

          def open(open) = @names.take(open.parameter).tap { |name| opened(name, open.set, open.size) }

          def opened(name, set, size)
            @opens << "#{name} \\in #{set}"
            @inner << Actions::Take.new(parameter: name, set:, size:)
          end

          # What a part takes, as an expression.
          def value(part, name, source)
            return @given.fetch(source.name) if source.is_a?(Slice::Given)

            made = @new_ids[source.at] if source.name == operation(source.at).id_name
            return made if made

            wanted = part.needs.find { |field| field.name == name } || raise(ArgumentError, "#{part.operation} takes no #{name}")
            answer(source, wanted)
          end

          # An answer of an earlier part, taken from the state that this part was given.
          def answer(source, wanted)
            called = @parts.fetch(source.at).part.ours(source.name).name
            played = @played[source.at]
            @answers[source] ||= played ? answered(called, played, source, wanted) : left_open(called, source, wanted)
          end

          def answered(called, played, source, wanted)
            check_type(played.part.operation, source.name, wanted)
            answer = played.definitions.answers.fetch(source.name)
            open = answer.open
            name = @names.take(called)
            note_origin(name, source, wanted.kind) if wanted.kind
            @lets << "#{name} == #{answer.definition}(#{(played.arguments + [open && open(open)].compact).join(", ")})"
            name
          end

          # Whether this id is one that the flow creates, which has no state before the flow. One read from a record that the flow
          # may have written can be either.
          def note_origin(name, source, kind)
            origin = @scope.origin(@parts, source)
            return @handed_on << name if origin.is_a?(Slice::Answered)
            return if origin.is_a?(Slice::Given)

            made = @new_ids.keys.select { |at| at < source.at }
            @unsure << name if made.any? { |at| operation(at).aggregate == kind } && (origin.nil? || changed?(origin.aggregate))
          end

          # Any value: the part that takes it judges it. An id can be one that this flow made before.
          def left_open(called, source, wanted)
            name = @names.take(called)
            if wanted.type == Id
              kinds = @parts.flat_map { |one| one.part.needs.select { |field| one.takes[field.name] == source }.map(&:kind) }.uniq
              made = @new_ids.select { |at, _| at < source.at }.values
              # The ids that the flow made before are among those of their kind already, but for an id of any kind.
              opened(name, "#{@scope.given(kinds.size == 1 ? wanted : wanted.with(kind: nil))}#{" \\cup {#{made.join(", ")}}" if made.any?}", (wanted.kind if kinds.size == 1))
            else
              constant = @scope.constant("#{@name}_#{called}", wanted, Values::NONE)
              opened(name, constant, constant)
            end
            name
          end

          # Pinky refuses an answer of another type, whatever its value.
          def check_type(operation, name, wanted)
            declared = Operations.answer(operation, name)
            return if declared && declared.type == wanted.type

            raise NoAnswer.new("#{@name} gives #{wanted.name} what #{operation} answers as #{name}, which is of another type, so it always refuses.",
                               "correct the flow, then run this again.")
          end

          def body(limits)
            ends = @scope.kinds.filter_map { |aggregate, kind| "#{kind.variable}' = #{@states.fetch(aggregate)}" if changed?(aggregate) }
            same = @scope.kinds.reject { |aggregate, _| changed?(aggregate) }.values
            ends << Records.unchanged(same) if same.any?
            first = Operations.labelled(limits)
            limits = Formula.list("/\\", first)
            rest = Formula.lines("/\\", @conditions + ends)
            # A label can't be inside what binds a name.
            return let(first.empty? ? rest : "#{limits}\n#{rest}") if @opens.empty?

            inner = "\\E #{@opens.join(",\n   ")} :\n  #{let(rest).gsub("\n", "\n  ")}"
            first.empty? ? inner : "#{limits}\n#{Formula.lines("/\\", [inner])}"
          end

          def changed?(aggregate) = @states.fetch(aggregate) != @scope.kinds.fetch(aggregate).variable

          def let(listed)
            @lets.empty? ? listed : "#{Formula.hang("LET ", @lets.join("\n"))}\n#{Formula.hang("IN ", listed)}"
          end

          # Two new ids of one kind are never the same.
          def created
            taken = @new_ids.keys
            @new_ids.map do |at, name|
              kind = @scope.kinds.fetch(operation(at).aggregate)
              free = "#{kind.ids} \\ DOMAIN #{kind.variable}"
              others = taken.take_while { |one| one != at }.select { |one| operation(one).aggregate == kind.aggregate }.map { |one| @new_ids.fetch(one) }
              set = others.empty? ? free : "(#{free}) \\ {#{others.join(", ")}}"
              Actions::Take.new(parameter: name, set:, size: kind.aggregate)
            end
          end

          def taken(field, here)
            hints = here.flat_map do |at|
              part = @parts.fetch(at).part
              takes = @parts.fetch(at).takes
              part.operation.input.fields.select { |one| takes[one.name] == Slice::Given.new(name: field.name) }.map { |one| @operations.hints(part.operation, one) }
            end
            Actions.take(@scope, @name, field, @given.fetch(field.name), hints.reduce(Values::NONE, :+))
          end
        end
      end
    end
  end
end
