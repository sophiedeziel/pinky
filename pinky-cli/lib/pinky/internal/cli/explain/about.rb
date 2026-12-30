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
          # A guard as it is told: what has to hold, and what a caller gets when it doesn't.
          Told = Data.define(:code, :condition, :next)
          private_constant :TYPES, :INVALID, :Told

          def initialize(mod, check)
            @module = mod
            @check = check
            # escape: Steep doesn't narrow a Ruby module by the module it extends.
            @contract = Contract::Declared.new((_ = mod), Contract::Check.new(modules: (_ = check.modules), search: check.search, proof: check.proof), nil, folder: App.folder).contract
          end

          def to_s = [title, *calls("everyone"), *calls("flows"), *statuses, *rules].join("\n\n")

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

          def call(call)
            # escape: a module says what a name stands for in a private method, as its calls do.
            called = (_ = @module).__send__(:_operation, call.name.to_sym)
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
            return ["  It refuses:", "    :invalid_input"] if called < Listing
            if called < Operation
              own = called.verb == :creates ? ["invalid_input"] : %w[invalid_input not_found]
              return ["  It refuses#{", in this order" if call.refusals.size > 1}:", *refused(called, own).map { |line| indented(line, 2) }]
            end

            parts = call.parts || []
            # escape: Steep doesn't narrow the union by the comparisons.
            flow = _ = called #: singleton(Flow)
            told = flow.parts.zip(parts).each_with_index.flat_map do |(part, recorded), at|
              own = (recorded&.refusals || []) & %w[invalid_input not_found]
              refused(part.operation, own).map { |line| indented("part #{at + 1}: #{line}", 2) }
            end
            said = "  Each part's refusals, in this order. An earlier part may already rule some of them out:"
            ["  It refuses:", "    :invalid_input", *(said if told.any?), *told]
          end

          # What an operation refuses: `own` are Pinky's codes that it can give here, and then come its guards.
          def refused(operation, own)
            # What a call is really given, so that the two can't differ.
            gives = Transition.new(operation)
            pinkys = own.map { |code| code == "not_found" ? ":not_found when there is no such #{Names.words(operation.aggregate)}" : ":invalid_input" }
            guards = [*status_guard(operation), *operation.guards.map { |guard| Told.new(code: guard.refusal, condition: guard.sentence, next: gives.refusal(guard).next) }]
            # Two in a row that a caller can't tell apart are one line. Any other one between them keeps them apart: it comes
            # before the second.
            told = guards.chunk_while { |one, other| [one.code, one.next] == [other.code, other.next] }.map do |same|
              ":#{same.fetch(0).code} unless #{same.map(&:condition).join(", and ")}#{advice(same.fetch(0).next)}"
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
            [Told.new(code:, condition: "the #{machine.name} of the #{Names.words(operation.aggregate)} is #{allowed.join(" or ")}", next: next_step)]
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
