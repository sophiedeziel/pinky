# frozen_string_literal: true

module Pinky
  module Internal
    class Contract
      # Makes the contract of one module, from what it declares and what a check that passed found out.
      class Declared
        # What a search tries when its bounds don't say (RFC 0012). RFC 0017 lets them say it (#133).
        VALUES = "field_limits_and_samples"
        # The numbers whose text is the same everywhere. A class of the app's own may write anything.
        NUMBERS = %w[Integer Float Rational Complex BigDecimal].freeze
        # A rule as the app wrote it, and what declares it.
        Written = Data.define(:on, :kind, :rule)
        private_constant :VALUES, :NUMBERS, :Written

        # `before` is the module's contract from the file there is, or nil, and `folder` the app's. `lose` are the values that
        # the file may forget, by the call and the input.
        def initialize(mod, check, before, folder: Dir.pwd, lose: nil)
          @module = mod
          @check = check
          @written_out = WrittenOut.new(folder)
          @remembered = (before&.calls || []).to_h { |call| [call.name, call.inputs] }
          @lose = lose || nothing
        end

        def contract
          Contract.new(format: FORMAT, module: @module.name.to_s, calls: calls.sort_by(&:name), rules:, search:,
                       constants: constants(@module, @module.__send__(:_inside)).sort_by(&:name),
                       aggregates: classes(Pinky::Aggregate).map { |kind| aggregate(kind) },
                       events: classes(Pinky::Event).map { |event| Event.new(name: short(event), fields: event.fields.map { |field| field(field) }) })
        end

        private

        def nothing = {}

        # The module's classes under `base`, by name, so that the order files were loaded in doesn't matter. Another name
        # for a class adds nothing.
        def classes(base)
          @module.__send__(:_inside).uniq.sort.filter_map do |constant|
            found = @module.const_get(constant, false) if @module.const_defined?(constant, false)
            found if found.is_a?(::Class) && found < base && found.name == "#{@module}::#{constant}"
          end
        end

        def calls
          @module.exposes.map { |name| call(name, "everyone") } + @module.exposes(to: :flows).map { |name| call(name, "flows") }
        end

        def call(name, to)
          called = @module.__send__(:_operation, name)
          if called < Pinky::Operation then operation(name.name, to, called)
          elsif called < Pinky::Flow then flow(name.name, to, called)
          else listing(name.name, to, called)
          end
        end

        def operation(name, to, operation)
          needs = Internal.inputs(operation)
          # The search calls it only inside a flow, whose own inputs say what was tried.
          inputs = to == "flows" ? needs.map { |field| field(field) } : inputs(name, operation, needs)
          Call.new(name:, kind: "operation", to:, in_part: (in_part(operation) unless to == "flows"), inputs:, answers: answers(operation), guards: guards(operation), parts: nil, answered: nil,
                   refusals: ["invalid_input", *(operation.verb == :creates ? [] : ["not_found"]), *codes(operation)])
        end

        def listing(name, to, listing)
          ListingDeclaration.check(listing)
          id = field(Internal::Field.own_id(listing.aggregate))
          Call.new(name:, kind: "listing", to:, inputs: listing.input.fields.map { |field| field(field) },
                   answers: [id, *shown(listing.aggregate, listing.answers)], guards: [], refusals: ["invalid_input"], parts: nil, answered: nil)
        end

        def flow(name, to, flow)
          plan = flow.plan
          known = sources(flow)
          parts = with_refusals(flow, parts(flow, known))
          # Of two parts that answer one name, the later one gives its value.
          answers = flow.parts.flat_map { |part| answers(part.operation).map { |field| field.with(name: part.ours(field.name.to_sym).name) } }
                        .to_h { |field| [field.name, field] }.values
          Call.new(name:, kind: "flow", to:, in_part: in_part(flow), inputs: inputs(name, flow, plan.input.fields),
                   answers:, guards: flow.parts.flat_map { |part| guards(part.operation) },
                   refusals: ["invalid_input", *parts.flat_map(&:refusals)], parts:,
                   answered: answers.map { |field| source(known.fetch(-1), field.name.to_sym).with(name: field.name) })
        end

        # What each part finds answered, by the flow's names, and last what the whole flow does. A value that a part answers
        # takes the place of any other of that name, the caller's too, as FlowRun does it. But a part that changes an
        # aggregate answers the id it was given, so that id keeps the place it came from: only a part that creates gives a
        # new one (RFC 0019).
        def sources(flow)
          known = [nothing_answered]
          flow.parts.each_with_index do |part, at|
            operation = part.operation
            given = answers(operation).reject { |field| operation.verb == :changes && field.name == operation.id_name.name }
            known << known.fetch(-1).merge(given.to_h do |field|
              [part.ours(field.name.to_sym), Taken.new(name: "", from: operation.name.to_s, part: at + 1, answer: field.name)]
            end)
          end
          known
        end

        # Where the value that the flow knows by this name comes from.
        def source(answered, ours) = answered[ours] || Taken.new(name: "", from: "caller", input: ours.name)

        def parts(flow, known)
          flow.parts.zip(known).map do |part, answered|
            takes = part.needs.map do |field|
              taken = source(answered || nothing_answered, part.ours(field.name))
              asked(taken.with(name: field.name.name), field, sources_of(flow, taken))
            end
            Part.new(operation: part.operation.name.to_s, takes:, refusals: [])
          end
        end

        # What a part takes, with what `field` asks of it that a value could fail. `kept` are the fields it was kept in, each
        # of which it may come from. An earlier part that judges the same value changes nothing here: else the day that part
        # asks for less, this one would seem to ask for more.
        def asked(taken, field, kept)
          return taken unless taken.part

          kind = field.kind
          min = field.min
          max = field.max
          taken.with(type: (field.type.to_s unless sure?(kept) { |one| one.type == field.type }),
                     of: (kind.name if kind && !sure?(kept) { |one| one.kind == kind }),
                     min: (min if min && !sure?(kept) { |one| (least = one.min) && least >= min }),
                     max: (max if max && !sure?(kept) { |one| (most = one.max) && most <= max }))
        end

        def sure?(kept, &test) = kept.any? && kept.all?(&test)

        # What the parts can refuse with, once the flow's own input is judged. A part judges again what an earlier part
        # answered. It refuses it only when it asks for something that the value may not have, and that no part has asked for
        # already. An aggregate that an earlier part has found or made exists.
        def with_refusals(flow, parts)
          exist = nothing_found
          judged = nothing_judged
          parts.zip(flow.parts).filter_map do |recorded, part|
            next unless part

            operation = part.operation
            takes = recorded.takes
            misfit = takes.any? { |taken| taken.refusable? && judged.none? { |one| one.source == taken.source && as_strict?(one, taken) } }
            judged.concat(takes)
            own = takes.find { |taken| taken.name == operation.id_name.name } unless operation.verb == :creates
            made = own && sources_of(flow, own).any? { |field| field.kind == operation.aggregate }
            known = own.nil? || made || exist.include?([operation.aggregate, own.source])
            exist << [operation.aggregate, own.source] if own
            recorded.with(refusals: [*(misfit ? ["invalid_input"] : []), *(known ? [] : ["not_found"]), *codes(operation)])
          end
        end

        # Whether a value that `one` lets through is never refused by `other`, which takes it from the same place.
        def as_strict?(one, other)
          least = one.min
          most = one.max
          [nil, one.type].include?(other.type) && [nil, one.of].include?(other.of) &&
            ((min = other.min).nil? || (!least.nil? && least >= min)) && ((max = other.max).nil? || (!most.nil? && most <= max))
        end

        # Before the first part. Each is a method, so that the variable it starts has its type.
        def nothing_answered = {}
        def nothing_judged = []
        def nothing_found = []

        # The fields that the value was kept in before it was answered, which no value past their limits gets into: of each
        # event that may have it, or of the aggregate for a read. What a method computes has a type and no known limit, and
        # a status, which is no field, gives none.
        def sources_of(flow, taken)
          at = taken.part or return []
          operation = flow.parts.fetch(at - 1).operation
          return [operation.id_field] if operation.verb != :reads && taken.answer == operation.id_name.name

          computed = operation.answers.find { |name, _| name.name == taken.answer }&.last
          return [computed] if computed

          kept = operation.verb == :reads ? operation.aggregate.fields : operation.emits.flat_map(&:fields)
          kept.select { |field| field.name.name == taken.answer }
        end

        # The codes of an operation's guards, in the order they are judged. Two guards in a row with one code are one point.
        # Two parts of a flow never are: a later one that starts to refuse with the code of the one before must show.
        def codes(operation) = guards(operation).map(&:refusal).chunk_while { |one, other| one == other }.map(&:first)

        # The machine's own guard first, when some status lets no event of the operation happen, then those of the app.
        def guards(operation)
          written = operation.guards.map { |guard| Guard.new(operation: operation.name.to_s, sentence: guard.sentence, refusal: guard.refusal.name, statuses: nil) }
          machine = operation.aggregate.machine
          return written unless machine && operation.verb == :changes

          allowed = machine.statuses.select { |status| operation.emits.any? { |event| machine.allows?(status, event) } }
          return written if allowed == machine.statuses

          code, = machine.refusal_for(operation.emits.fetch(0))
          [Guard.new(operation: operation.name.to_s, sentence: "the #{Names.words(operation.aggregate)}'s #{machine.name} allows it",
                     refusal: code.name, statuses: allowed.map(&:name).sort), *written]
        end

        # What a call of the operation answers with: its id, unless it reads, then what it declares.
        def answers(operation)
          return shown(operation.aggregate, operation.answers) if operation.verb == :reads

          fields = operation.emits.flat_map(&:fields).to_h { |field| [field.name, field] }
          [field(operation.id_field), *operation.answers.keys.map { |name| answered(name, fields.fetch(name).type.to_s) }]
        end

        # What a read or a listing shows of an aggregate: its fields and its status, or what its own methods compute.
        def shown(aggregate, answers)
          types = aggregate.fields.to_h { |field| [field.name, field.type.to_s] }
          answers.map { |name, typed| answered(name, typed ? typed.type.to_s : types.fetch(name, "Symbol")) }
        end

        def answered(name, type) = Field.new(name: name.name, type:, of: nil, min: nil, max: nil, tried: nil, not_allowed: nil)

        def field(field) = answered(field.name, field.type.to_s).with(of: field.kind&.name, min: field.min, max: field.max)

        # The proof's own plays count too, which only the search that the levels rest on knows of.
        def in_part(called) = (true if @check.proof.levels.search.left_out.key?(called))

        # The kinds that a plain id was given, or none when the search never made the call.
        def kinds(called) = @check.search.coverage.tried.key?(called) ? @check.search.coverage.kinds.map(&:to_s) : []

        # The inputs with what the search tried for each, and what it remembers: a value that was tried once and that the
        # limits no longer allow stays, so that it is missed if they allow it again, until a `lose:` drops it (RFC 0016, "The
        # ratchet").
        def inputs(name, called, fields)
          tried = @check.search.coverage.tried[called]
          fields.map do |field|
            next field(field).with(kinds: (kinds(called) unless field.kind)) if field.type == Id

            values = (tried&.fetch(field.name) || []).map { |value| value.is_a?(Integer) ? value : value.to_s }
            known = @remembered.fetch(name, []).find { |input| input.name == field.name.name && input.type == field.type.to_s }
            # Only an Integer field has limits.
            kept = ([*known&.tried, *known&.not_allowed] - values - @lose.fetch([name, field.name.name.to_s], [])).select { |value| field.problem(value) }
            field(field).with(tried: values, not_allowed: (kept.grep(Integer).uniq.sort if kept.any?),
                              given: (@check.search.bounds.tries(field, called).size if in_part(called)))
          end
        end

        # Every rule that the module declares, each with its level. One that the check says nothing about is a bug.
        def rules
          known = @check.proof.levels.rules.select { |guarantee| Contract.in?(guarantee.on, @module) }
          left_out = known.find { |guarantee| declared.none? { |one| one.rule.equal?(guarantee.rule) } }
          if left_out
            Internal.misdeclared "#{left_out.on} has a rule, and isn't directly in #{@module}, so its contract would leave the rule out",
                                 "move #{left_out.on} out of the module that is around it."
          end
          declared.map do |declared|
            on, kind, rule = declared.on, declared.kind, declared.rule
            found = known.find { |guarantee| guarantee.on == on && guarantee.rule.equal?(rule) }
            raise ArgumentError, "the check has no level for a rule of #{on}.\nNext: check #{@module} with every module it is linked to." unless found

            Rule.new(on: short(on), kind:, sentence: found.sentence, level: found.level.name, refusal: rule.refusal&.name, accept: found.accept&.name, because: found.because)
          end.sort_by { |rule| [rule.on, rule.kind, rule.sentence] }
        end

        def declared
          aggregates = classes(Pinky::Aggregate).flat_map do |kind|
            machine = kind.machine
            invariants = kind.invariants.map { |rule| Written.new(on: kind, kind: "invariant", rule:) }
            machine ? [*invariants, Written.new(on: kind, kind: "machine", rule: machine)] : invariants
          end
          aggregates + [*classes(Pinky::Operation), *classes(Pinky::Flow)].flat_map { |on| on.postconditions.map { |rule| Written.new(on:, kind: "postcondition", rule:) } }
        end

        def search
          found = @check.search
          bounds = found.bounds
          Search.new(steps: bounds.steps, per_kind: bounds.per_kind, states: bounds.states, inputs: bounds.inputs, values: (bounds.to_h[:values] || VALUES).to_s, exhausted: @check.proof.levels.search.exhausted,
                     steps_covered: found.steps_covered, linked_in_part:)
        end

        # The calls that the search left inputs out of, and that aren't this module's.
        def linked_in_part
          own = @module.exposes.map { |name| @module.__send__(:_operation, name) }
          linked = (@check.proof.levels.search.left_out.keys - own).map do |called|
            home, _, short = called.name.to_s.rpartition("::")
            # escape: Steep doesn't narrow the union by the comparison.
            fields = called < Pinky::Flow ? (_ = called).plan.input.fields : Internal.inputs(called)
            name = Names.snake(short).name
            Linked.new(module: home, name:, inputs: inputs("#{home}.#{name}", called, fields))
          end
          linked.sort_by { |call| [call.module, call.name] } if linked.any?
        end

        def aggregate(kind)
          machine = kind.machine
          Aggregate.new(name: short(kind), fields: kind.fields.map { |field| field(field) }, machine: machine && machine(machine))
        end

        def machine(machine)
          moves = machine.moves.map { |move| Move.new(event: short(move.event), from: move.from&.name, to: move.to&.name, refusal: move.refusal&.name) }
          Machine.new(name: machine.name.name, refusal: machine.refusal.name, moves:)
        end

        # The constants in the module and in the classes and modules inside it, but for those classes and modules (RFC 0022).
        # One whose value isn't written out has only its name, whatever it holds: else the file would change with it. A
        # private one of a class inside isn't seen: Ruby doesn't list it, and only Pinky's modules note their own.
        def constants(home, names)
          names.uniq.flat_map do |name|
            next [] if home.autoload?(name, false) || !home.const_defined?(name, false)

            value = home.const_get(name, false)
            if ::Module === value
              # Another name for a module is followed where it is defined.
              next value.name == "#{home.name}::#{name}" ? constants(value, value.constants(false)) : []
            end

            said = @written_out.value(home, name)
            text = constant(said) unless WrittenOut::NOT.equal?(said)
            [Constant.new(name: "#{home.name}::#{name}".delete_prefix("#{@module}::"), value: text || NOT_WRITTEN_OUT)]
          end
        end

        def constant(value)
          return single(value) unless ::Array === value

          held = value.map { |one| constant(one) }
          "[#{held.join(", ")}]" if held.all?
        end

        # String#inspect depends on the machine's locale.
        def single(value)
          case value
          when ::String then Value.utf8?(value) ? JSON.generate(Value.plain(value).encode(Encoding::UTF_8)) : Value.plain(value).dump
          when ::Numeric then value.inspect if NUMBERS.include?(value.class.name)
          end
        end

        def short(named) = named.name.to_s.delete_prefix("#{@module}::")
      end
    end
  end
end
