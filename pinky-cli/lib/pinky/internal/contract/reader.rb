# frozen_string_literal: true

module Pinky
  module Internal
    class Contract
      # Reads a contract file. Everything in it must be what this version knows, with nothing missing and nothing more: a
      # part that is skipped would read as "no difference". So its text must be what Pinky writes for it, to the byte: the
      # versions of JSON differ in what they pass over, such as a comment or a key written twice. Only a rule's level may
      # be unknown, since that list is open (RFC 0007), and comparing never counts it as a pass.
      #
      # What the writer leaves out when there is nothing to say, such as a limit, reads the same when it was taken out by
      # hand. Where the rest of the file shows that it was there, it is an error too.
      class Reader
        # Names a key written twice, as after a bad merge. Some versions of JSON don't ask it, and keep the last one: some of
        # those know `allow_duplicate_key:`, and `as_written` finds it whatever the version.
        class Keys < Hash
          def []=(name, value)
            raise JSON::ParserError, "#{name} is written twice" if key?(name)

            super
          end
        end
        private_constant :Keys

        def initialize(text, name)
          @text = text
          @name = name
        end

        def contract
          text = @text.dup.force_encoding(Encoding::UTF_8)
          wrong "it isn't UTF-8 text" unless text.valid_encoding?

          top = object(JSON.parse(text, object_class: Keys, allow_duplicate_key: false), "the file")
          format = top["format"]
          unless format.is_a?(Integer) && READ.include?(format)
            raise Unreadable.new("The contract file of #{@name} has the format #{format.inspect}, and this version of Pinky reads #{READ.first(READ.size - 1).join(", ")} and #{READ.last}.",
                                 "use a version of Pinky that reads it, or move one minor release at a time.")
          end
          @format = format
          as_written(read(top), text)
        rescue JSON::ParserError => e
          wrong e.message.lines.first.to_s.chomp
        end

        private

        # Keys that format 1 doesn't have (RFC 0023).
        def since_2(*keys) = @format == 1 ? [] : keys

        # Keys that formats 1 and 2 don't have (RFC 0016).
        def since_3(*keys) = @format < 3 ? [] : keys

        # Git may have changed the line ends.
        def as_written(contract, text)
          written = contract.to_s
          given = text.gsub("\r\n", "\n")
          return contract if given == written

          line = given.lines.zip(written.lines).index { |one, other| one != other } || given.lines.size
          wrong "line #{line + 1} isn't as Pinky wrote it: something is written twice, added or laid out in another way"
        end

        def read(top)
          only(top, "the file", %w[format module calls rules search constants aggregates events] + since_3("spec"))
          name = text(top, "module")
          wrong "it is of the module #{name}" unless name == @name

          calls = once(list(top, "calls") { |held| call(held) }, "calls") { |held| held.name }
          check_answers(calls, name)
          Contract.new(format: @format, module: name, calls:,
                       rules: once(list(top, "rules") { |held| rule(held) }, "rules") { |rule| [rule.on, rule.kind, rule.sentence] },
                       search: search(object(top["search"], "search"), calls),
                       constants: once(list(top, "constants") { |held| constant(held) }, "constants") { |held| held.name },
                       aggregates: once(list(top, "aggregates") { |held| aggregate(held) }, "aggregates") { |held| held.name },
                       events: once(list(top, "events") { |held| event(held) }, "events") { |held| held.name },
                       spec: (spec(object(top["spec"], "spec")) if top.key?("spec")))
        end

        def spec(held)
          only(held, "spec", %w[path files rows outside not_compared])
          files = sorted(list(held, "files") { |file| fingerprint(file) }, "files") { |file| file.name }
          wrong "spec has no file" if files.empty?
          Spec.new(path: text(held, "path"), files:, rows: sorted(list(held, "rows") { |row| row(row) }, "rows") { |row| [row.group, row.name] },
                   outside: sorted(texts(held, "outside"), "outside") { |name| name }, not_compared: sorted(texts(held, "not_compared"), "not_compared") { |name| name })
        end

        # Pinky writes these in order, so another order is an edit that would read as no difference.
        def sorted(held, name, &key)
          once(held, name, &key)
          held.sort_by(&key) == held ? held : wrong("#{name} isn't in order")
        end

        def fingerprint(held)
          only(held, "a file of the spec", %w[name sha256])
          sha256 = text(held, "sha256")
          wrong "a file of the spec has a sha256 that isn't one" unless sha256.match?(/\A\h{64}\z/)
          Fingerprint.new(name: text(held, "name"), sha256:)
        end

        # A row that is done has a level, which may be one that this version doesn't know, and only such a row has one.
        def row(held)
          status = one_of(held, "status", %w[open not_checked not_built done])
          only(held, "a row", %w[group name status] + (status == "done" ? ["level"] : []))
          Row.new(group: text(held, "group"), name: text(held, "name"), status:, level: (text(held, "level") if status == "done"))
        end

        def call(held)
          kind = one_of(held, "kind", %w[operation flow listing])
          only(held, "a call", %w[name kind to inputs answers guards refusals] + since_2("in_part") + (kind == "flow" ? %w[parts answered] : []))
          written_before(text(held, "name")) if kind == "flow" && !held.key?("answered")
          to = one_of(held, "to", %w[everyone flows])
          searched = kind != "listing" && to == "everyone"
          in_part = held["in_part"]
          wrong "in_part isn't true, or is on a call that the search doesn't make" unless !held.key?("in_part") || (in_part == true && searched)
          inputs = fields(held, "inputs", searched:, in_part: in_part == true)
          parts = parts(held, inputs) if kind == "flow"
          refusals = texts(held, "refusals")
          wrong "the refusals of a flow aren't those of its parts" if parts && refusals != ["invalid_input", *parts.flat_map(&:refusals)]

          wrong "#{held["name"]} says that it was tried in part, and has no input" if in_part && inputs.empty?
          answers = fields(held, "answers")
          answered = answered(held, answers, inputs, parts) if parts
          Call.new(name: text(held, "name"), kind:, to:, in_part: (true if in_part), inputs:, answers:, guards: list(held, "guards") { |guard| guard(guard) },
                   refusals:, parts:, answered:)
        end

        # `searched` says that they are the inputs of a call that the search makes, and `in_part` that it left some out.
        def fields(held, name, searched: false, in_part: false) = once(list(held, name) { |field| field(field, searched, in_part) }, name) { |held| held.name }

        # The search gives every input of a call it makes a value, but for an id, and says which.
        def field(held, searched, in_part)
          tried = searched && held["type"] != "Pinky::Id"
          plain = searched && !tried && !held.key?("of")
          only(held, "a field", %w[name type of min max] + (tried ? %w[tried not_allowed] : []) + (plain ? since_2("kinds") : []) + (tried && in_part ? ["given"] : []))
          wrong "the input #{held["name"]} doesn't say what was tried" if tried && !held.key?("tried")
          wrong "the input #{held["name"]} doesn't say which kinds it was given" if plain && @format > 1 && !held.key?("kinds")
          wrong "the input #{held["name"]} doesn't say how many values it was given" if tried && in_part && !held.key?("given")

          field = Field.new(name: text(held, "name"), type: text(held, "type"), of: text?(held, "of"), min: number?(held, "min"), max: number?(held, "max"),
                    tried: values?(held, "tried"), not_allowed: values?(held, "not_allowed"),
                    kinds: (once(texts(held, "kinds"), "kinds") { |kind| kind } if held.key?("kinds")), given: number?(held, "given"))
          wrong "the input #{field.name} was given no value" if field.given && field.given.to_i < 1
          wrong "the input #{field.name} was given fewer values than were tried" if field.given && field.given.to_i < field.tried.to_a.size
          wrong "#{field.name} has a min: above its max:" if field.min && field.max && field.min.to_i > field.max.to_i
          type = field.type == "Integer" ? Integer : String
          wrong "the input #{field.name} has a tried value that isn't #{field.type}" unless [*field.tried, *field.not_allowed].all?(type)
          wrong "the input #{field.name} has a tried value that its limits don't allow" unless field.tried.to_a.all? { |value| field.allows?(value) }
          wrong "the input #{field.name} was given more values than its limits allow" if field.given && field.min && field.max && field.given.to_i > field.max.to_i - field.min.to_i + 1
          wrong "the input #{field.name} has a value under not_allowed that its limits allow" if field.not_allowed&.any? { |value| field.allows?(value) }

          field
        end

        def guard(held)
          only(held, "a guard", %w[operation sentence refusal statuses])
          Guard.new(operation: text(held, "operation"), sentence: text(held, "sentence"), refusal: text(held, "refusal"),
                    statuses: (texts(held, "statuses") if held.key?("statuses")))
        end

        # What the calls of this module answer is in the file, so a part that is one of them can't give anything else. What
        # another module's operation answers, or one that isn't exposed, only checking again can tell.
        def check_answers(calls, name)
          known = calls.to_h { |call| [call.name, call.answers.map(&:name)] }
          (calls.flat_map { |call| call.parts || [] }.flat_map(&:takes) + calls.flat_map { |call| call.answered || [] }).each do |taken|
            home, _, own = taken.from.rpartition("::")
            answers = known[Names.snake(own).name] if home == name
            wrong "#{taken.name} comes from #{taken.answer} of #{taken.from}, which doesn't answer it" if answers && !answers.include?(taken.answer.to_s)
          end
        end

        # What a part takes comes from the flow's own input, or from a part before it.
        def parts(held, inputs)
          parts = list(held, "parts") { |part| part(part) }
          parts.each_with_index do |part, at|
            part.takes.each { |taken| check_source(taken, "#{taken.name} of #{part.operation}", inputs, parts.take(at)) }
          end
        end

        # Where the flow's answers come from: one line for each, in their order.
        def answered(held, answers, inputs, parts)
          answered = list(held, "answered") { |taken| taken(taken, asks: false) }
          wrong "answered doesn't name the flow's answers, in their order" unless answered.map(&:name) == answers.map(&:name)

          answered.each { |taken| check_source(taken, "the answer #{taken.name}", inputs, parts) }
        end

        # `before` are the parts that it may come from.
        def check_source(taken, what, inputs, before)
          place = taken.part
          if place.nil?
            return if inputs.any? { |input| input.name == taken.input }

            wrong "#{what} comes from the input #{taken.input}, which the flow doesn't have"
          end
          return if place.between?(1, before.size) && before.fetch(place - 1).operation == taken.from

          wrong "#{what} comes from #{taken.from}, which isn't part #{place}, or isn't before it"
        end

        def part(held)
          only(held, "a part", %w[operation takes refusals])
          Part.new(operation: text(held, "operation"), takes: once(list(held, "takes") { |taken| taken(taken) }, "takes") { |held| held.name }, refusals: texts(held, "refusals"))
        end

        # `asks` says that it may ask something of the value, as a part does.
        def taken(held, asks: true)
          name = text(held, "name")
          from = text(held, "from")
          only(held, "what a part takes", from == "caller" ? %w[name from input] : %w[name from part answer] + (asks ? %w[type of min max] : []))
          return Taken.new(name:, from:, input: text(held, "input")) if from == "caller"

          min = number?(held, "min")
          max = number?(held, "max")
          wrong "#{name} has a min: above its max:" if min && max && min > max

          Taken.new(name:, from:, part: number(held, "part"), answer: text(held, "answer"), type: text?(held, "type"), of: text?(held, "of"), min:, max:)
        end

        def rule(held)
          only(held, "a rule", %w[on kind sentence level refusal accept because])
          # Pinky expects more than :runtime of every rule, and the app says why it settles for less.
          wrong "a rule is at the level runtime, and doesn't say that the app accepts it" if held["level"] == "runtime" && !held.key?("accept")
          wrong "a rule accepts a lower level, and doesn't say why" if held.key?("accept") && !held.key?("because")

          Rule.new(on: text(held, "on"), kind: one_of(held, "kind", %w[invariant machine postcondition]), sentence: text(held, "sentence"),
                   level: text(held, "level"), refusal: text?(held, "refusal"), accept: text?(held, "accept"), because: text?(held, "because"))
        end

        def search(held, calls)
          only(held, "search", %w[steps per_kind states values exhausted steps_covered] + since_2("inputs", "linked_in_part"))
          exhausted = held["exhausted"]
          wrong "exhausted isn't true or false" unless exhausted == true || exhausted == false

          steps = bound(held, "steps")
          covered = number(held, "steps_covered")
          wrong "steps_covered is below 0" if covered.negative?
          wrong "the search covers #{covered} steps of #{steps}" if covered > steps
          linked = linked(held) if held.key?("linked_in_part")
          in_part = calls.any?(&:in_part) || !linked.nil?
          # One that covered every step may have left inputs out, and then it names the call (RFC 0023).
          wrong "the search says that it finished, or that it stopped early, and its steps say otherwise" if exhausted ? covered < steps : covered == steps && !in_part
          wrong "the search says that it left no input out, and a call was tried in part" if exhausted && in_part

          inputs = bound(held, "inputs") if @format > 1
          check_limit(calls, linked, inputs) if inputs
          check_tried(calls, linked) if covered == steps
          Search.new(steps:, per_kind: bound(held, "per_kind"), states: bound(held, "states"),
                     inputs:, values: text(held, "values"), exhausted:, steps_covered: covered, linked_in_part: linked)
        end

        def linked(held)
          linked = list(held, "linked_in_part") do |call|
            only(call, "a linked call", %w[module name inputs])
            Linked.new(module: text(call, "module"), name: text(call, "name"), inputs: fields(call, "inputs", searched: true, in_part: true))
          end
          wrong "linked_in_part has no call" if linked.empty?
          wrong "linked_in_part has a call of this module" if linked.any? { |call| call.module == @name }
          wrong "linked_in_part has a call with no input" if linked.any? { |call| call.inputs.empty? }
          once(linked, "linked_in_part") { |call| [call.module, call.name] }
        end

        # A call is in part when it had more inputs than the limit, and only then. How many ids there were isn't in the file,
        # but a plain id had one for each kind at least.
        def check_limit(calls, linked, limit)
          whole, in_part = calls.partition { |call| call.in_part.nil? }
          over = whole.find { |call| product(call.inputs.map { |input| input.kinds&.size || input.tried&.size || 1 }) > limit }
          wrong "#{over.name} had more inputs than inputs: allows, and doesn't say that it was tried in part" if over

          given = in_part.to_h { |call| [call.name, call.inputs] }.merge(linked.to_a.to_h { |call| ["#{call.module}.#{call.name}", call.inputs] })
          given.each do |name, inputs|
            next if inputs.any? { |input| input.type == "Pinky::Id" }

            wrong "#{name} says that it was tried in part, and had no more inputs than inputs: allows" if product(inputs.map { |input| input.given.to_i }) <= limit
          end
        end

        # A search that covered every step made each call in part, so each of its fields has a value that was tried. One that
        # stopped early may have stopped inside the call, or before it when only the proof made it: then nothing is under `tried`.
        def check_tried(calls, linked)
          [*calls.select(&:in_part), *linked.to_a].each do |call|
            field = call.inputs.find { |input| input.given && input.tried.to_a.empty? }
            wrong "the input #{field.name} of #{call.name} was given values, and none was tried" if field
          end
        end

        def product(counts) = counts.reduce(1) { |all, count| all * count }

        # The settings file takes nothing below 1 either.
        def bound(held, name)
          value = number(held, name)
          value < 1 ? wrong("#{name} is below 1") : value
        end

        def constant(held)
          only(held, "a constant", %w[name value])
          Constant.new(name: text(held, "name"), value: text(held, "value"))
        end

        def aggregate(held)
          only(held, "an aggregate", %w[name fields machine])
          Aggregate.new(name: text(held, "name"), fields: fields(held, "fields"), machine: (machine(object(held["machine"], "machine")) if held.key?("machine")))
        end

        def machine(held)
          only(held, "a machine", %w[name refusal moves])
          Machine.new(name: text(held, "name"), refusal: text(held, "refusal"), moves: list(held, "moves") { |move| move(move) })
        end

        def move(held)
          only(held, "a move", %w[event from to refusal])
          wrong "a move has neither from nor to" unless held.key?("from") || held.key?("to")

          Move.new(event: text(held, "event"), from: text?(held, "from"), to: text?(held, "to"), refusal: text?(held, "refusal"))
        end

        def event(held)
          only(held, "an event", %w[name fields])
          Event.new(name: text(held, "name"), fields: fields(held, "fields"))
        end

        def object(value, place) = value.is_a?(Hash) ? value : wrong("#{place} isn't an object")

        def only(held, place, known)
          more = held.keys - known
          wrong "#{place} has #{more.first}, which this version doesn't know" if more.any?
        end

        def list(held, name)
          value = held[name]
          return wrong("#{name} isn't a list") unless value.is_a?(Array)

          value.map { |one| yield object(one, "an entry of #{name}") }
        end

        def once(held, name, &known)
          held.uniq(&known).size == held.size ? held : wrong("#{name} has an entry twice")
        end

        def text(held, name) = text?(held, name) || wrong("#{name} is missing")

        def text?(held, name)
          value = held[name]
          return value if value.is_a?(String)
          return unless held.key?(name)

          wrong "#{name} isn't a text"
        end

        def number(held, name) = number?(held, name) || wrong("#{name} is missing")

        def number?(held, name)
          value = held[name]
          return value if value.is_a?(Integer)
          return unless held.key?(name)

          wrong "#{name} isn't a whole number"
        end

        def one_of(held, name, known)
          value = text(held, name)
          known.include?(value) ? value : wrong("#{name} is #{value}, which this version doesn't know")
        end

        def texts(held, name)
          value = held[name]
          value.is_a?(Array) && value.all?(String) ? value : wrong("#{name} isn't a list of texts")
        end

        def values?(held, name)
          value = held[name]
          return unless held.key?(name)

          value.is_a?(Array) && value.all? { |one| one.is_a?(Integer) || one.is_a?(String) } ? value : wrong("#{name} isn't a list of values")
        end

        # Any earlier version of the file is the same, so taking another one wouldn't help.
        def written_before(flow)
          raise Unreadable.new("The contract file of #{@name} doesn't say where the answers of #{flow} come from: a version of Pinky that " \
                               "didn't record it wrote it.",
                               "remove the file, and check again. To compare with an earlier commit, check that commit with this version " \
                               "of Pinky first. A new file doesn't remember the values that were tried under other limits.")
        end

        def wrong(problem)
          raise Unreadable.new("The contract file of #{@name} can't be read: #{problem}.",
                               "take the file from the commit you compare with, and check again. Nobody edits it by hand.")
        end
      end
    end
  end
end
