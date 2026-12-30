# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      module Explain
        # What one module does, in words. The facts are those of its contract, so that the two can't disagree. What a contract
        # leaves out, the next step of a refusal and the part that an answer of a flow comes from, is read where it is declared.
        class About
          TYPES = { "Integer" => "a whole number", "String" => "a text", "Pinky::Id" => "an id" }.freeze
          # Every call can refuse with it, so it is said once for a module.
          INVALID = ":invalid_input is for an input that is missing, unknown, of another type, past its limits, or a text that isn't valid UTF-8."
          # What a call is refused with: the code, what has to hold, and what a caller is told to do. `missing` is what isn't
          # there, in words, for :not_found.
          Refusal = Data.define(:code, :conditions, :next, :missing) do
            # @implements Refusal

            def initialize(code:, conditions: [], next: nil, missing: nil) = super
          end
          private_constant :TYPES, :INVALID, :Refusal

          def initialize(mod, check)
            @module = mod
            @check = check
            # escape: Steep doesn't narrow a Ruby module by the module it extends.
            @contract = Contract::Declared.new((_ = mod), Contract::Check.new(modules: (_ = check.modules), search: check.search, proof: check.proof), nil, folder: App.folder).contract
          end

          def to_s = [title, *calls("everyone"), *calls("flows"), *statuses, *rules].join("\n\n")

          # The same facts as data, for --json.
          def to_h
            {
              module: @module.name, calls: @contract.calls.map { |call| described(call) }, machines:,
              rules: own_rules.map { |rule| Check::Facts.rule(@check, rule, rule.pass?) }, search: Check::Facts.search(@check)
            }
          end

          private

          def title
            head = @contract.calls.empty? ? "#{@module.name} exposes nothing, so nobody can call it." : @module.name.to_s
            [head, *("It has #{list(holds)}." if holds.any?), *(INVALID if @contract.calls.any?)].join("\n")
          end

          # What follows, since a large module takes hundreds of lines and its rules come last.
          def holds
            anyone, flows = @contract.calls.partition { |call| call.to == "everyone" }
            [some(anyone, "call", "that anyone can make"), some(flows, "operation", "that only a flow can use"), some(own_rules, "rule", "(#{levels})")].compact
          end

          # How many there are, or nil for none.
          def some(all, noun, what) = ("#{Levels.counted(all.size, noun)} #{what}" if all.any?)

          def levels
            return "how strongly they hold isn't known" if @check.levels.unsteady

            own_rules.group_by(&:level).sort_by { |level, _| Levels::KNOWN.index(level) || Levels::KNOWN.size }
                     .map { |level, same| "#{same.size} #{level == :runtime ? "checked at runtime only" : level}" }.join(", ")
          end

          def own_rules = @check.rules.select { |rule| Contract.in?(rule.on, @module) }

          def calls(to)
            calls = @contract.calls.select { |call| call.to == to }
            return [] if calls.empty?

            [to == "everyone" ? "What anyone can call:" : "What only a flow can use:", *calls.map { |call| indented(call(call), 1) }]
          end

          # escape: a module says what a name stands for in a private method, as its calls do.
          def called(call) = (_ = @module).__send__(:_operation, call.name.to_sym)

          def described(call)
            called = called(call)
            # escape: Steep doesn't narrow the union by the comparisons. This is nil when the call isn't one.
            operation = (called < Operation ? called : nil) #: singleton(Operation)?
            # escape: the same.
            flow = (called < Flow ? called : nil) #: singleton(Flow)?
            # escape: the same.
            listing = (called < Listing ? called : nil) #: singleton(Listing)?
            {
              name: call.name, kind: call.kind, to: call.to, verb: operation&.verb, aggregate: (operation || listing)&.aggregate,
              inputs: call.inputs.map { |input| { name: input.name, type: input.type, of: input.of, min: input.min, max: input.max } },
              answers: call.answers.each_with_index.map { |answer, at| { name: answer.name, type: answer.type, of: answer.of, from: from(call.answered&.fetch(at)) } },
              parts: (flow&.parts || []).zip(call.parts || []).filter_map { |part, recorded| part(recorded, part.operation) if recorded },
              refusals: all_refusals(call, called).map { |part, refusal| { part:, code: refusal.code, unless: refusal.conditions, next: refusal.next } }
            }
          end

          def part(recorded, operation)
            { operation:, verb: operation.verb, aggregate: operation.aggregate, takes: recorded.takes.map { |taken| { name: taken.name, from: from(taken) } } }
          end

          # The caller's input, or the answer of an earlier part, by its place from 1. Nil outside a flow.
          def from(taken) = taken && { input: taken.input, part: taken.part, answer: taken.answer }

          def machines
            @contract.aggregates.filter_map do |aggregate|
              machine = aggregate.machine or next
              { aggregate: aggregate.name, name: machine.name, moves: machine.moves.map { |move| { event: move.event, from: move.from, to: move.to } } }
            end
          end

          def call(call)
            called = called(call)
            lines = ["#{@module.name}.#{call.name}#{"(#{call.inputs.map { |input| "#{input.name}:" }.join(", ")})" if call.inputs.any?}: #{does(called)}"]
            lines += call.inputs.map { |input| "  #{input.name}: #{typed(input)}" }
            lines += parts(call, called) + answers(call, called)
            (lines + refusals(call, called)).join("\n")
          end

          def does(called)
            if called < Flow then "does all of its parts, or nothing"
            elsif called < Listing then "lists every #{Names.words(called.aggregate)}#{" that meets its condition" if called.where}, in no promised order"
            else
              # escape: Steep doesn't narrow the union by the comparisons.
              operation = _ = called #: singleton(Operation)
              "#{operation.verb} #{article(Names.words(operation.aggregate))}"
            end
          end

          def typed(field)
            of = field.of
            limits = [*("at least #{field.min}" if field.min), *("at most #{field.max}" if field.max)]
            [of ? "the id of #{article(worded(of))}" : TYPES.fetch(field.type, field.type), *(limits.join(" and ") if limits.any?)].join(", ")
          end

          # Of a flow, with where each value comes from: an answer under a name that an earlier part used, such as another
          # aggregate's id, shows here and nowhere else (RFC 0019).
          def answers(call, called)
            return [] if call.answers.empty?
            return ["  It answers a list, each with #{list(call.answers.map(&:name))}."] if call.kind == "listing"
            return ["  It answers #{list(call.answers.map(&:name))}."] unless called < Flow

            # escape: Steep doesn't narrow the union by the comparisons.
            from = sources(call, _ = called)
            ["  It answers:", *call.answers.map { |answer| "    #{answer.name}, from #{from.fetch(answer.name)}" }]
          end

          # Of two parts that answer one name, the later one gives its value. But a part that changes an aggregate answers the
          # id that it was given, so that id keeps the place it came from.
          def sources(call, flow)
            flow.parts.zip(call.parts || []).each_with_index.with_object(Hash.new) do |((part, recorded), at), from|
              operation = part.operation
              part.answers.each { |name| from[name.name] = "part #{at + 1}, #{operation}" }
              own = recorded&.takes&.find { |taken| taken.name == operation.id_name.name } if operation.verb == :changes
              from[part.id_name.name] = own.part ? "part #{own.part}, #{own.from}" : "the caller's #{own.input}" if own
            end
          end

          def parts(call, called)
            parts = call.parts or return []
            # escape: only a flow has parts.
            flow = _ = called #: singleton(Flow)

            ["  Its parts, in order:", *parts.each_with_index.map do |part, at|
              takes = part.takes.map { |taken| "#{taken.name} from #{taken.part ? "part #{taken.part}, as #{taken.answer}" : "the caller's #{taken.input}"}" }
              "    #{at + 1}. #{part.operation} #{does(flow.parts.fetch(at).operation)}.#{" It takes #{list(takes)}." if takes.any?}"
            end]
          end

          # In the order a call is judged. A flow's own input comes first, then what each part can refuse. Which of those an
          # earlier part rules out isn't worked out: the contract lists them all, and the two must not disagree.
          def refusals(call, called)
            own, parts = all_refusals(call, called).partition { |part, _| part.nil? }
            order = ", in this order" if !(called < Flow) && call.refusals.size > 1
            said = "  Each part's refusals, in this order. An earlier part may already rule some of them out:"
            ["  It refuses#{order}:", *own.map { |_, refusal| indented(refused(refusal), 2) }, *(parts.any? ? [said] : []),
             *parts.map { |part, refusal| indented("part #{part}: #{refused(refusal)}", 2) }]
          end

          # Each with the place of the part that refuses, or nil for the call itself.
          def all_refusals(call, called)
            invalid = Refusal.new(code: :invalid_input)
            return [[nil, invalid]] if called < Listing
            if called < Operation
              own = called.verb == :creates ? ["invalid_input"] : %w[invalid_input not_found]
              return of_operation(called, own).map { |refusal| [nil, refusal] }
            end

            # escape: Steep doesn't narrow the union by the comparisons.
            flow = _ = called #: singleton(Flow)
            told = flow.parts.zip(call.parts || []).each_with_index.flat_map do |(part, recorded), at|
              own = (recorded&.refusals || []) & %w[invalid_input not_found]
              of_operation(part.operation, own).map { |refusal| [at + 1, refusal] }
            end
            [[nil, invalid], *told]
          end

          def refused(refusal)
            return ":#{refusal.code} when there is no such #{refusal.missing}" if refusal.missing

            ":#{refusal.code}#{" unless #{refusal.conditions.join(", and ")}" if refusal.conditions.any?}#{advice(refusal.next)}"
          end

          # What an operation refuses: `own` are Pinky's codes that it can give here, and then come its guards.
          def of_operation(operation, own)
            # What a call is really given, so that the two can't differ.
            gives = Transition.new(operation)
            kind = Names.words(operation.aggregate)
            pinkys = own.map { |code| code == "not_found" ? Refusal.new(code: :not_found, conditions: ["the #{kind} exists"], missing: kind) : Refusal.new(code: :invalid_input) }
            guards = [*status_guard(operation), *operation.guards.map { |guard| Refusal.new(code: guard.refusal, conditions: [guard.sentence], next: gives.refusal(guard).next) }]
            # Two in a row that a caller can't tell apart are one line. Any other one between them keeps them apart: it comes
            # before the second.
            told = guards.chunk_while { |one, other| [one.code, one.next] == [other.code, other.next] }.map do |same|
              same.fetch(0).with(conditions: same.flat_map(&:conditions))
            end
            [*pinkys, *told]
          end

          # The machine's own guard.
          def status_guard(operation)
            machine = operation.aggregate.machine
            return [] unless machine && operation.verb == :changes

            allowed = machine.statuses.select { |status| operation.emits.any? { |event| machine.allows?(status, event) } }
            return [] if allowed == machine.statuses

            code, next_step = machine.refusal_for(operation.emits.fetch(0))
            [Refusal.new(code:, conditions: ["the #{machine.name} of the #{Names.words(operation.aggregate)} is #{allowed.join(" or ")}"], next: next_step)]
          end

          def advice(text) = text ? "\n  Next: #{text}" : ""

          def statuses
            @contract.aggregates.filter_map do |aggregate|
              machine = aggregate.machine or next
              moves = machine.moves.map do |move|
                from = move.from ? "from #{move.from}" : "when it is created"
                "  #{from}, #{worded(move.event)}#{move.to ? " leads to #{move.to}" : " leaves it there"}"
              end
              ["The #{machine.name} of #{article(worded(aggregate.name))}:", *moves].join("\n")
            end
          end

          def rules
            rules = own_rules
            return ["It has no rule."] if rules.empty?
            # Without an answer, every rule reads as checked at runtime only (#229), and that isn't what is known of it.
            if @check.levels.unsteady
              return [["What must stay true. How strongly isn't known, since the check behind this has no answer:", *rules.map { |rule| "  #{told(rule)}" }].join("\n")]
            end

            known = rules.group_by { |rule| strength(rule) }.sort_by { |_, same| Levels::KNOWN.index(same.fetch(0).level) || Levels::KNOWN.size }
            ["What must stay true, and how strongly that is known:",
             *known.map { |said, same| ["  #{said}", *same.map { |rule| "    #{told(rule)}" }].join("\n") }]
          end

          def told(rule)
            accepted = " The app accepts #{rule.accept}, because: #{rule.because}" if rule.accept
            "#{rule.sentence} (#{rule.on.name.to_s.delete_prefix("#{@module.name}::")})#{".#{accepted}" if accepted}"
          end

          def strength(rule)
            case rule.level
            when :proved then "Proved: no call can break these, whatever the state and the input. This trusts that the app's code reads nothing from outside, such as the clock."
            when :searched then "#{rule.words[0].to_s.upcase}#{rule.words[1..]}. No run broke these. A longer run, or another value, still might."
            when :runtime then "Checked at runtime only: a call that would break one of these raises an error, and stores nothing."
            else "#{rule.words}."
            end
          end

          # A class's own name in words, from its name: "rides used" for `Passes::RidesUsed`.
          def worded(name) = Names.snake(name.split("::").last.to_s).name.tr("_", " ")
          def article(noun) = "#{noun.match?(/\A[aeiou]/) ? "an" : "a"} #{noun}"
          def indented(text, by) = text.lines(chomp: true).map { |line| "#{"  " * by}#{line}" }.join("\n")

          def list(names)
            *first, last = names
            first.empty? ? last.to_s : "#{first.join(", ")} and #{last}"
          end
        end
      end
    end
  end
end
