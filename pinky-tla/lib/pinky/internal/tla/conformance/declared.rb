# frozen_string_literal: true

require "pinky/internal/slice"
require_relative "code"
require_relative "limits"

module Pinky
  module Internal
    module TLA
      # Compares a spec with the code of its module (RFC 0016, "Conformance").
      module Conformance
        # What a module declares, compared with its spec, by reading both: who can call what, its inputs and their limits, its
        # refusal codes, the fields and the statuses of its records, the parts of its flows, and where it starts. Nothing runs, so it
        # says nothing of what a call does.
        #
        #   declared = TLA::Conformance::Declared.of(spec, modules, folder: "spec")
        #   declared.rows       # what differs
        #   declared.compared   # what agrees
        #   declared.uncompared # what Pinky leaves out, each with the reason
        Declared = Data.define(:rows, :compared, :uncompared) do
          # @implements Declared

          # `modules` are all those of the app, and `folder` is where its specs are. Raises NoAnswer for a spec that connects in another way
          # than Pinky works out, requirements that use another module's spec, and an input whose ASSUME gives another type than the code. Without
          # `reader`, the Reader that read the spec, half of another module's flow is refused too. What another spec has is compared there: `uncompared`
          # names each of its rules and actions that read what this spec gives as empty.
          def self.of(spec, modules, folder:, reader: nil) = Declared::Comparison.new(spec, modules, folder, reader).declared
        end

        class Declared
          # Something to look at. `group` is :action, :record, :start or :outside, and `status` is :open, :not_built or :outside: what the
          # module has and the spec doesn't. `line` is in the spec, or nil when nothing there is about it.
          Row = Data.define(:group, :name, :status, :reason, :line)

          # One thing that agrees: `what` is :exposed, :inputs, :types, :limits, :codes, :fields, :statuses, :parts or :start, and `name` says
          # of what, such as "Board.passengers".
          Agrees = Data.define(:what, :name, :line)

          # One thing that isn't compared, and why.
          Left = Data.define(:name, :reason, :line)

          # Finds them.
          class Comparison
            # What is compared here, whole.
            READ = %i[start records operations].freeze
            # What the export writes for a part, after the name of its operation, besides its answers and their _any_….
            PARTS = %w[allowed after keeps].freeze
            private_constant :READ, :PARTS

            def initialize(spec, modules, folder, reader = nil)
              @asked = Connection.new(spec, modules, reader:).asked(folder) # First: nothing here says anything of a filter in Next.
              @contents = Contents.of(spec)
              @text = Contents::Text.new(spec)
              @root = spec.root
              @modules = modules
              @code = Code.new(spec, modules)
              @limits = Limits.new(Evaluator.new(spec), @text, @root)
              @rows = []
              @compared = []
              @uncompared = []
            end

            def declared
              calls
              records
              start
              @contents.open.each { |item| leave(item.uses == [:other] ? "#{item.unit}!#{item.name}" : item.name, item.reason.to_s, item.line) if item.marks.any? || !item.uses.intersect?(READ) }
              Declared.new(rows: @rows.uniq.freeze, compared: @compared.uniq.freeze, uncompared: @uncompared.uniq.freeze)
            end

            private

            def row(group, name, status, reason, line) = @rows << Row.new(group:, name:, status:, reason:, line:)
            def agrees(what, name, line) = @compared << Agrees.new(what:, name:, line:)
            def leave(name, reason, line) = @uncompared << Left.new(name:, reason:, line:)
            def short(named) = Export::Names.short(named)
            def plain(name) = name.sub(/__\d+\z/, "")

            # Everything that is compared is read with the spec's own names. A flow can call the parts that another spec has for an operation, such as
            # Passes!UseRide_allowed or an answer of it: that spec compares them, and Connection has compared how they are used here. Anything
            # else of another spec is refused, by its name.
            def find(name, flow: false)
              found = @text.find(@root, name) || raise(ArgumentError, "no definition of #{name}")
              mine = @text.reach([found]).select { |one| @text.own?(@text.unit(one)) } if flow
              other = mine ? mine.flat_map { |one| @text.calls(one) }.find { |one| !@text.own?(@text.unit(one)) && !part?(one) } : @text.foreign(found.body, @text.unit(found))
              return found unless other

              raise NoAnswer.new("#{@root.name}.tla:#{found.line}: Pinky can't compare #{name} with the code: it uses #{other.name} of #{@text.unit(other).name} through INSTANCE, and names can mean something else there.",
                                 "write what it says in #{@root.name}.tla.")
            end

            # Each call of Operations has its operation or its flow, which anyone may call, and each of those that writes has its branch.
            def calls
              asked = @asked.to_h { |one| [one, @code.own[one.name] || @code.own[plain(one.name)]] }
              asked.each { |one, call| call ? compare(one, call) : row(:action, one.name, :not_built, "no operation or flow #{one.name} in #{@root.name}", one.line) }
              @code.exposed.reject { |call| asked.value?(call) || (@code.written(call) & @code.held).empty? }.each do |call|
                row(:outside, short(call), :outside, "anyone can call it, it changes #{(@code.written(call) & @code.held).join(", ")}, and Operations has no branch for it", nil)
              end
              (@code.exposed.flat_map { |call| @code.written(call) }.uniq - @code.held).each { |kind| leave(kind.to_s, "the spec has no variable for it", nil) }
            end

            def compare(asked, call)
              action = find(asked.name, flow: call < Pinky::Flow)
              found = flow(call) if call < Pinky::Flow
              return row(:action, asked.name, :open, "it changes nothing that the spec has", asked.line) if (@code.written(call) & @code.held).empty?

              if @code.exposed.include?(call) then agrees(:exposed, asked.name, asked.line)
              else row(:action, asked.name, :open, "the spec has a branch for it, and nobody can call it alone: expose it, or take the branch out", asked.line)
              end
              fields, new_ids = found ? taken(found) : inputs(call)
              names(asked, action, fields, new_ids)
              fields.each { |field| type(asked, action, field) }
              conditions = conditions(action.body, deep: !found)
              limits(asked.name, action, conditions, fields.reject { |field| field.type == Id })
              strays(asked.name, action, conditions, fields.select { |field| field.type == Id }.map { |field| field.name.name } + new_ids, found ? nil : call)
              codes(asked.name, action, found ? here(found).map(&:operation) : [call])
              parts(asked.name, action, found) if found
            end

            # What a call of an operation takes from its caller, and the id that it makes.
            def inputs(operation) = operation.verb == :creates ? [operation.input.fields, [operation.id_name.name]] : [[operation.id_field, *operation.input.fields], []]

            def flow(call) = Slice.of(@code.written(call).fetch(0), @modules).flows.find { |one| one.flow == call } || raise(ArgumentError, "no slice has #{call}")
            def here(found) = found.parts.select { |part| @code.held.include?(part.operation.aggregate) }

            # The same for a flow, of what the parts that are here take.
            def taken(found)
              needed = here(found).flat_map { |part| part.takes.values.grep(Slice::Given).map(&:name) }
              made = found.flow.parts.select { |part| @code.held.include?(part.operation.aggregate) && part.operation.verb == :creates }
              [found.flow.plan.input.fields.select { |field| needed.include?(field.name) }, made.map { |part| part.id_name.name }]
            end

            def names(asked, action, fields, new_ids)
              theirs = action.parameters.map { |name| plain(name) }
              ours = fields.map { |field| field.name.name } + new_ids
              return agrees(:inputs, asked.name, action.line) if theirs.sort == ours.sort

              (theirs - ours).each { |name| row(:action, asked.name, :not_built, "the spec takes #{name}, and the code doesn't", action.line) }
              (ours - theirs).each { |name| row(:outside, "#{asked.name}.#{name}", :outside, "the code takes it, and the spec doesn't", action.line) }
            end

            # An ASSUME of another type hides every value that a caller can give (RFC 0016, "The numbers allowed, compared and tried").
            def type(asked, action, field)
              name = action.parameters.find { |one| plain(one) == field.name.name } or return
              wanted = { Integer => "Int", String => "STRING" }[field.type]
              said = asked.types.fetch(name, [])
              wrong, line = said.find { |type, _| type != wanted }
              return agrees(:types, "#{asked.name}.#{field.name}", said.first&.last || asked.line) if !wrong && said.any? == !wanted.nil?

              gives = wrong ? "its ASSUME says #{wrong}" : "the spec takes it from ids"
              raise NoAnswer.new("#{@root.name}.tla:#{line || asked.line}: #{asked.name} takes #{field.name}, which is #{wanted || "an id"} in the code, and #{gives}.",
                                 wanted ? "write \\subseteq #{wanted} for its constant, or correct its type in the code." : "take it from the ids that a caller can give, or correct its type in the code.")
            end

            # What has to hold for a whole call, each on its own. With `deep`, also what the definitions that it calls ask, in the
            # names of this one. `lets` are the definitions of the LETs around it, which come before those of the spec.
            def asks(body, deep: false, lets: [])
              case body.form
              when :let then asks(body.parts.fetch(0), deep:, lets: lets + body.definitions)
              when :exists then asks(body.parts.fetch(1), deep:, lets:)
              when :operator then body.value == "/\\" ? body.parts.flat_map { |part| asks(part, deep:, lets:) } : [body]
              when :label then [body.with(parts: body.parts.map { |part| inside(part, lets) })]
              when :call
                called = @text.find(@root, body.value.to_s) if deep && lets.none? { |one| one.name == body.value }
                return [body] unless called && @text.shares?(@root, body.value.to_s)

                asks(with(called.body, called.parameters.zip(body.parts.map { |part| inside(part, lets) }).to_h), deep:)
              else [body]
              end
            end

            # An expression with the LETs around it, when it uses one of their names.
            def inside(expression, lets)
              return expression if every(expression).none? { |one| one.form == :call && lets.any? { |let| let.name == one.value } }

              Spec::Expression.new(form: :let, value: nil, parts: [expression], definitions: lets, line: expression.line)
            end

            # An expression with what is given for each parameter in its place. A name that it binds itself can be one of the caller's, and
            # Limits reads no such expression.
            def with(expression, given)
              return given.fetch(expression.value.to_s, expression) if expression.form == :parameter

              expression.with(parts: expression.parts.map { |part| with(part, given) }, definitions: expression.definitions.map { |one| one.with(body: with(one.body, given)) })
            end

            def conditions(body, deep: false) = asks(body, deep:).select { |one| invalid?(one) }
            def invalid?(expression) = expression.form == :label && plain(expression.value.to_s) == "invalid_input"

            # A condition called invalid_input that isn't the limit of one input, or that doesn't always have to hold.
            # One about an input that the code doesn't take has its row already.
            def strays(name, action, conditions, ids, operation)
              about = action.parameters.reject { |one| ids.include?(plain(one)) }
              read = conditions.select { |one| about.any? { |parameter| about?(one, parameter) } || (operation && kind_first?(one, operation)) }.map { |one| [one.line, one.value] }
              all = (operation ? @text.reach([action]) : [action]).flat_map { |one| @text.nodes(one) }.select { |one| invalid?(one) }
              all.reject { |one| read.include?([one.line, one.value]) }.each do |one|
                row(:action, name, :open, "its invalid_input isn't the limit of a number or a text that the caller gives, so Pinky can't compare it", one.line)
              end
            end

            def about?(expression, name) = every(expression).any? { |one| one.form == :parameter && one.value == name }

            # The limits that a definition puts on these fields, for every number. They come before anything else, so they are all of them.
            def limits(name, definition, conditions, fields)
              fields.each do |field|
                parameter = definition.parameters.find { |one| plain(one) == field.name.name } or next
                asked = conditions.select { |one| about?(one, parameter) }
                called = "#{name}.#{field.name}"
                line = asked.first&.line || definition.line
                if field.type == String
                  next agrees(:limits, called, line) if asked.empty?

                  next row(:action, name, :open, "the spec refuses some values of #{field.name} as invalid_input, and the code has no limit for a text", line)
                end
                agree(called, line, :action, name, field) { @limits.of_conditions(asked, parameter, field) }
              end
            end

            # Whether the block finds a number on which the two differ.
            def agree(called, line, group, name, field)
              number, allowed = yield
              return agrees(:limits, called, line) unless number

              row(group, name, :open, "the code #{allowed ? "allows" : "refuses"} #{number} for #{field.name}, and the spec #{allowed ? "doesn't" : "allows it"}", line)
            rescue Limits::Unread => e
              row(group, name, :open, "the limits of #{field.name} aren't compared: #{e.message}", e.line)
            end

            def codes(name, action, operations)
              labels = @text.reach([action]).flat_map { |one| @text.nodes(one) }.select { |node| node.form == :label }.to_h { |node| [plain(node.value.to_s), node.line] }
              labels.delete("invalid_input") # It is what the limits say.
              ours = operations.flat_map { |one| refusals(one) }.uniq
              # In a machine that allows the call in every status, its code is there and never refuses. The spec may have it.
              labels = labels.except(*(operations.filter_map { |one| status_code(one) } - ours))
              return agrees(:codes, name, action.line) if labels.keys.sort == ours.sort

              (labels.keys - ours).each { |code| row(:action, name, :not_built, "the spec refuses with :#{code}, and the code never does", labels.fetch(code)) }
              (ours - labels.keys).each { |code| row(:outside, "#{name} :#{code}", :outside, "the code can refuse with it, and the spec never does", action.line) }
            end

            # The codes that an operation can refuse with, in RFC 0004's order.
            def refusals(operation)
              machine = operation.aggregate.machine
              status = status_code(operation) if machine && (machine.statuses - machine.statuses_for(operation.emits)).any?
              found = operation.verb == :creates ? nil : "not_found"
              [found, status, *operation.guards.map { |guard| guard.refusal.name }].compact.uniq
            end

            def status_code(operation)
              machine = operation.aggregate.machine
              machine.refusal_for(operation.emits.fetch(0)).first.name if machine && operation.verb == :changes
            end

            # RFC 0016, "Conformance": the same parts as its action, in the same order. What each part is given is Parts' to compare, with the flow's row.
            def parts(name, action, found)
              ours = here(found).map(&:operation)
              asks, others = asks(action.body).partition { |one| one.form == :call && one.value.to_s.end_with?("_allowed") }
              asks = asks.map { |one| @code.from_spec(one.value.to_s).delete_suffix("_allowed") }
              beside = others.find { |one| !invalid?(one) && !effect?(one) && !(one.form == :call && one.value.to_s.end_with?("_keeps")) }
              does = stored(action)
              changing = ours.reject { |one| one.verb == :reads }.map { |one| @code.called(one) }
              missing = "the code runs #{listed(ours.map { |one| @code.called(one) })}, and the spec asks #{listed(asks)}" if asks != ours.map { |one| @code.called(one) }
              missing ||= "the code changes records with #{listed(changing)}, and the spec with #{listed(does)}" if does.sort != changing.sort
              missing ||= "it asks something beside its parts, which the code doesn't" if beside
              return row(:action, name, :open, missing, beside&.line || action.line) if missing

              agrees(:parts, name, action.line)
              here(found).each { |part| answered(part) if @text.find(@root, "#{@code.called(part.operation)}_allowed") } # Another spec compares its own parts.
            end

            # The parts that the new value of a variable rests on, through the names of its LETs. One whose records are only read for what
            # another part is given isn't stored, so of a part only the records that it starts from are followed.
            # It finds a part that the new value doesn't use at all, and not one whose effect is undone after it.
            def stored(action)
              nodes = @text.nodes(action)
              named = nodes.flat_map(&:definitions).to_h { |one| [one.name, one.body] }
              unread = named.dup # Each is read once, however often it is named.
              left = nodes.select { |node| node.form == :operator && node.value == "=" && node.parts.fetch(0).form == :primed }.map { |node| node.parts.fetch(1) }
              # escape: an empty list doesn't say what it will hold.
              found = [] #: Array[String]
              while (one = left.pop)
                name = one.form == :call ? @code.from_spec(one.value.to_s) : ""
                part = name.end_with?("_after") && !named.key?(name)
                found << name.delete_suffix("_after") if part
                left.concat(part ? one.parts.first(1) : one.parts)
                left.concat([unread.delete(name)].compact)
              end
              found
            end

            def listed(names) = names.empty? ? "nothing" : names.join(", ")

            # Whether a definition of another spec is one that the export writes for a part of its operations: its _allowed, _after, _keeps, an
            # answer, such as CheckSession_account_id, and the _any_… of a field or an answer. Its whole action and a helper such as SellPass_prices
            # aren't. Connection has refused a _keeps where its _after leaves nothing open.
            def part?(definition)
              name = "#{@text.unit(definition).name}_#{definition.name}"
              @code.operations.any? do |called, operation|
                word = name.delete_prefix("#{called}_")
                word != name && (PARTS.include?(word) || operation.answers.key?(word.to_sym) || any(operation).include?(word))
              end
            end

            # The names of what the export writes for a value that it couldn't follow: SellPass_any_name for a field, or any_answer_rides.
            def any(operation)
              fields = [*operation.aggregate.fields.map(&:name), operation.aggregate.machine&.name].compact
              [*fields.map { |field| "any_#{field}" }, *operation.answers.keys.map { |answer| "any_answer_#{answer}" }]
            end

            def effect?(expression) = every(expression).any? { |one| %i[primed unchanged].include?(one.form) }

            # What an earlier part answered is judged by the part that takes it (RFC 0016, "Flows"), and any limit that a part has of its own.
            def answered(part)
              name = "#{@code.called(part.operation)}_allowed"
              definition = find(name)
              conditions = conditions(definition.body)
              fields = part.operation.input.fields.reject { |field| field.type == Id }.select do |field|
                parameter = definition.parameters.find { |one| plain(one) == field.name.name }
                part.takes[field.name].is_a?(Slice::Answered) || (parameter && conditions.any? { |one| about?(one, parameter) })
              end
              limits(name, definition, conditions, fields)
              own_id(name, definition, conditions, part)
            end

            # An id that an earlier part answered can be of another kind, and the part refuses that first. The caller's own can't.
            def own_id(name, definition, conditions, part)
              operation = part.operation
              id = definition.parameters.find { |one| plain(one) == operation.id_name.name } or return
              asked = conditions.select { |one| about?(one, id) }
              return if asked.empty? && !part.takes[operation.id_name].is_a?(Slice::Answered)

              ids = "#{@code.called(operation.aggregate)}Ids"
              return agrees(:limits, "#{name}.#{id}", asked.fetch(0).line) if asked.any? && asked.all? { |one| kind_first?(one, operation) }

              row(:action, name, :open, "it takes an id that an earlier part answers, which can be of another kind: write invalid_input:: #{id} \\in #{ids} \\cup #{ids}_elsewhere, as its first condition", asked.first&.line || definition.line)
            end

            # `invalid_input:: sailing_id \in SailingIds \cup SailingIds_elsewhere`, which any id of this kind passes.
            def kind_first?(condition, operation)
              asked = condition.parts.fetch(0)
              ids = "#{@code.called(operation.aggregate)}Ids"
              asked.value == "\\in" && asked.parts.fetch(0).form == :parameter && plain(asked.parts.fetch(0).value.to_s) == operation.id_name.name && union(asked.parts.fetch(1)).sort == [ids, "#{ids}_elsewhere"]
            end

            # The records of each aggregate: its fields, what each can be, and its statuses.
            def records
              sets = @contents.items.select { |item| item.uses.include?(:records) }
              others = @contents.items.select { |item| item.uses == [:other] }.map(&:unit)
              @code.kinds.each do |variable, kind|
                next row(:record, variable, :not_built, "no aggregate for #{variable} in #{@root.name}", @root.variables.fetch(variable)) unless kind

                home = Connection.owned(kind).home
                next leave(@code.called(kind), "#{home}.tla says what these records hold, so Pinky compares them in that spec", @root.variables.fetch(variable)) if others.include?(home)

                item = sets.find { |one| plain(one.name) == @code.called(kind) && @text.modules.any? { |unit| unit.name == one.unit && @text.own?(unit) } }
                next row(:record, @code.called(kind), :open, "the spec has no set of its records: write #{@code.called(kind)} == [field: values, …]", @root.variables.fetch(variable)) unless item

                fields(kind, find(item.name))
              end
              known = @code.held.map { |kind| @code.called(kind) }
              sets.reject { |item| known.include?(plain(item.name)) || item.uses != [:records] }.each { |item| row(:record, item.name, :open, "Pinky can't tell which aggregate these are the records of", item.line) }
            end

            def fields(kind, definition)
              name = definition.name
              body = definition.body
              theirs = Array(body.value).map(&:to_s).zip(body.parts).to_h
              machine = kind.machine
              ours = kind.fields.map { |field| field.name.name } + [*machine&.name&.name]
              agrees(:fields, name, definition.line) if theirs.keys.sort == ours.sort
              (theirs.keys - ours).each { |field| row(:record, name, :not_built, "the spec has a field #{field}, and the code doesn't", definition.line) }
              (ours - theirs.keys).each { |field| row(:outside, "#{name}.#{field}", :outside, "the code has this field, and the spec doesn't", definition.line) }
              kind.fields.each { |field| theirs[field.name.name]&.then { |set| values(name, field, set) } }
              statuses(name, machine, theirs[machine.name.name]) if machine
            end

            # What a field can be.
            def values(name, field, set)
              called = "#{name}.#{field.name}"
              return leave(called, "NotCompared: #{set.parts.first&.value}", set.line) if set.form == :operator && set.value == "NotCompared"
              return agree(called, set.line, :record, name, field) { @limits.of_set(set, field) } if field.type == Integer

              right = field.type == String ? set.value == "STRING" && set.form == :operator : any_id?(set)
              return agrees(:limits, called, set.line) if right

              row(:record, name, :open, "#{field.name} is #{field.type == String ? "a text in the code: write STRING" : "an id of any kind in the code: write AnyId, with every set of ids in it"}", set.line)
            end

            # The union of every set of ids that the spec has.
            def any_id?(set)
              return any_id?(find(set.value.to_s).body) if set.form == :call && set.parts.empty?

              every = @root.constants.keys.select { |name| name.match?(Connection::Links::IDS) || name == Connection::Links::OTHERS }
              union(set).sort == every.sort
            end

            def union(set)
              return [set.value.to_s] if set.form == :constant

              set.form == :operator && set.value == "\\cup" ? set.parts.flat_map { |part| union(part) } : [""]
            end

            def statuses(name, machine, set)
              return unless set

              theirs = @limits.members(set).map(&:to_s)
              ours = machine.statuses.map(&:name)
              return agrees(:statuses, "#{name}.#{machine.name}", set.line) if theirs.sort == ours.sort

              (theirs - ours).each { |status| row(:record, name, :not_built, "the spec has a status #{status}, and the code doesn't", set.line) }
              (ours - theirs).each { |status| row(:outside, "#{name}.#{machine.name} #{status}", :outside, "the code has this status, and the spec doesn't", set.line) }
            rescue Limits::Unread => e
              row(:record, name, :open, "the statuses aren't compared: #{e.message}", e.line)
            end

            # The empty store is a state of Init.
            def start
              init = find("Init")
              outside = @code.outside
              asked, left = all_of(init.body).partition { |one| (@text.called(one, @root).flat_map { |other| @text.nodes(other) } + every(one)).none? { |node| node.form == :variable && outside.include?(node.value) } }
              left.each { |one| leave("Init", "it is about what is outside the app", one.line) }
              empty = @code.kinds.keys.to_h { |variable| [variable, Evaluator::Values::Function.new({})] }
              wrong = asked.find { |one| !@limits.truth(one, before: empty) }
              wrong ? row(:start, "Init", :open, "the code starts with no records at all, and Init doesn't", wrong.line) : agrees(:start, "Init", init.line)
            rescue Limits::Unread => e
              row(:start, "Init", :open, "it isn't compared: #{e.message}", e.line)
            end

            def all_of(body) = body.form == :operator && body.value == "/\\" ? body.parts.flat_map { |part| all_of(part) } : [body]
            def every(expression) = [expression, *[*expression.parts, *expression.definitions.map(&:body)].flat_map { |part| every(part) }]
          end
        end
      end
    end
  end
end
