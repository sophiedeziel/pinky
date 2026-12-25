# frozen_string_literal: true

module Pinky
  module Internal
    module Signatures
      # The signatures of one module, as RBS. What the app writes itself, such as a method of an aggregate, is left out:
      # Pinky can't know what it returns, and RBS refuses a method declared twice.
      #
      # An input, and what a flow's rules see, are of classes with no name. So each is an interface here, which only a
      # signature can name: a class would look like a constant that the app could use.
      class ModuleText
        SENTENCE = "String sentence"
        RULE = "?refusal: Symbol?, ?next: String?, ?accept: Pinky::Internal::level?, ?because: String?"
        private_constant :SENTENCE, :RULE

        def initialize(mod)
          @module = mod
        end

        def to_s
          parts = [["extend Pinky::Module", *calls],
                   *kind(Event).map { |event| event(event) },
                   *kind(Aggregate).map { |aggregate| aggregate(aggregate) },
                   *kind(Operation).map { |operation| operation(operation) },
                   *kind(Flow).map { |flow| flow(flow) },
                   *kind(Listing).map { |listing| listing(listing) }]
          "#{MARK} from what the module declares. Don't edit it: Pinky writes over it.\n" \
            "#{block("module #{@module}", parts.flat_map { |part| ["", *part] }.drop(1)).join("\n")}\n"
        end

        private

        # The module's classes under `base`, by name, so that the order files were loaded in doesn't matter.
        def kind(base)
          @module.__send__(:inside).uniq.sort.filter_map do |constant|
            found = @module.const_get(constant, false)
            # Another name for a class adds nothing.
            found if found.is_a?(::Class) && found < base && found.name == "#{@module}::#{constant}"
          end
        end

        def calls
          @module.exposes.map do |name|
            called = @module.__send__(:operation, name)
            check(called)
            asked, answered = asked_and_answered(called)
            "def self.#{name}: (#{fields(asked)}) -> Pinky::Internal::Answer[#{answered}]"
          end
        end

        def event(event) = block("class #{short(event)} < Pinky::Event", values(event, types(event.fields)))

        def aggregate(aggregate)
          block("class #{short(aggregate)} < Pinky::Aggregate", values(aggregate, state(aggregate)) + evolve(aggregate))
        end

        def operation(operation)
          check(operation)
          state = short(operation.aggregate)
          before = [*(state unless operation.verb == :creates)]
          lines = input(operation.input.fields)
          lines << "def self.requires: (#{SENTENCE}, refusal: Symbol, ?next: String?) { (#{[*before, "input"].join(", ")}) -> bool } -> void"
          unless operation.verb == :reads
            lines << "def self.ensures: (#{SENTENCE}, #{RULE}) { (#{[*before, state, "input"].join(", ")}) -> bool } -> void"
            lines << "def decide: (#{[*before, "input"].join(", ")}) -> Array[#{operation.emits.map { |event| short(event) }.join(" | ")}]"
          end
          block("class #{short(operation)} < Pinky::Operation", lines)
        end

        def flow(flow)
          plan = flow.plan
          kinds = flow.parts.to_h { |part| [part.aggregate_name, part.operation.aggregate] }
          shown = plan.sights.reject { |_, sight| sight.hidden? }
          # Before the flow, there is nothing yet of what its parts create.
          created = flow.parts.uniq(&:aggregate_name).select { |part| part.operation.verb == :creates }.map(&:aggregate_name)
          types = shown.to_h { |name, sight| [name, sight.own? ? short(kinds.fetch(name)) : sight_name(kinds.fetch(name))] }
          foreign = shown.reject { |_, sight| sight.own? }.to_h { |name, sight| [kinds.fetch(name), sight.reads || []] }

          lines = input(plan.input.fields)
          foreign.each { |kind, reads| lines.concat(interface(sight_name(kind), reads.map { |read| answers(read) }.reduce({}, :merge))) }
          lines.concat(interface("_Before", types.to_h { |name, type| [name, created.include?(name) ? "#{type}?" : type] }))
          lines.concat(interface("_After", types))
          lines << "def self.ensures: (#{SENTENCE}, #{RULE}) { (_Before, _After, input) -> bool } -> void"
          block("class #{short(flow)} < Pinky::Flow", lines)
        end

        def listing(listing)
          check(listing)
          given = [short(listing.aggregate), *("input" if listing.input.fields.any?)]
          block("class #{short(listing)} < Pinky::Listing",
                [*input(listing.input.fields),
                 "def self.where: () { (#{given.join(", ")}) -> bool } -> Pinky::Internal::Where",
                 "              | () -> Pinky::Internal::Where?"])
        end

        # Raises unless it is declared whole.
        def check(called)
          if called < Operation then Declaration.check(called)
          elsif called < Listing then ListingDeclaration.check(called)
          elsif called < Flow then called.plan
          end
        end

        # The readers of an event or an aggregate, and how to build one. `known` is what it holds: its fields,
        # and for an aggregate its status, which only the machine writes.
        def values(value, known)
          lines = known.map { |name, type| "attr_reader #{name}: #{type}" }
          lines << "def initialize: (#{fields(value.fields)}) -> void"
          lines << "def with: (#{fields(value.fields, optional: true)}) -> instance"
          lines << "def to_h: () -> #{record(known)}" if known.any?
          lines
        end

        # What each event's line is given and gives. One line of evolve is one overload.
        def evolve(aggregate)
          state = short(aggregate)
          creations, changes = aggregate.evolve.lines.partition(&:creation)
          return [] if creations.empty? && changes.empty?

          block = "[self: singleton(#{state})] -> #{state} } -> void"
          creates = creations.map { |line| short(line.event) }.map { |event| "(singleton(#{event})) { (#{event}) #{block}" }
          on = changes.map { |line| short(line.event) }.map { |event| "(singleton(#{event})) ?{ (#{state}, #{event}) #{block}" }
          [*block("interface _Evolve", [*overloads("creates", creates), *overloads("on", on)]),
           *overloads("self.evolve", ["() { (_Evolve) [self: _Evolve] -> void } -> Pinky::Internal::Evolve", "() -> Pinky::Internal::Evolve"])]
        end

        def overloads(name, types)
          types.each_with_index.map { |type, i| i.zero? ? "def #{name}: #{type}" : "#{" " * (name.size + 4)}| #{type}" }
        end

        def input(fields)
          return ["type input = Pinky::Internal::Input"] if fields.empty?

          # `to_h` too, so that an event with the same fields can be built with **input.to_h.
          known = types(fields)
          [*interface("_Input", { **known, to_h: record(known) }), "type input = Pinky::Internal::Input & _Input"]
        end

        # RBS takes several types here only in parentheses.
        def interface(name, readers)
          block("interface #{name}", readers.map { |reader, type| "def #{reader}: () -> #{type.include?(" | ") ? "(#{type})" : type}" })
        end

        # What a call takes, and what it answers with.
        def asked_and_answered(called)
          if called < Operation
            fields = called.input.fields
            [called.verb == :creates ? fields : [Field.own_id(called.aggregate), *fields], record(answers(called))]
          elsif called < Listing
            [called.input.fields, "Array[#{record({ called.id_name => "Pinky::Id", **answers(called) })}]"]
          else
            # escape: Steep doesn't narrow what is left of the union.
            flow = (_ = called) #: singleton(Flow)
            answered = flow.parts.flat_map { |part| answers(part.operation).map { |name, type| [part.ours(name), type] } }
            [flow.plan.input.fields, record(answered.to_h)]
          end
        end

        # The names an operation or a listing answers with, each with its type. Pinky adds the id of what an operation
        # creates or changes, and its other names are its events' fields.
        def answers(reader)
          return answered(reader, state(reader.aggregate)) unless reader < Operation && reader.verb != :reads

          # escape: Steep doesn't narrow the union by the comparison here.
          decides = (_ = reader) #: singleton(Operation)
          { reader.id_name => "Pinky::Id", **answered(reader, types(decides.emits.flat_map(&:fields))) }
        end

        def answered(reader, types) = reader.answers.to_h { |name, typed| [name, typed ? typed.type.to_s : types.fetch(name)] }

        # What an aggregate's state holds.
        def state(aggregate)
          known = types(aggregate.fields)
          machine = aggregate.machine
          known[machine.name] = statuses(machine) if machine
          known
        end

        def types(fields) = fields.to_h { |field| [field.name, field.type.to_s] }

        def statuses(machine) = machine.statuses.empty? ? "nil" : machine.statuses.map { |status| literal(status) }.join(" | ")

        def fields(fields, optional: false) = fields.map { |field| "#{"?" if optional}#{field.name}: #{field.type}" }.join(", ")

        def record(types) = "{ #{types.map { |name, type| "#{plain?(name) ? "#{name}:" : "#{literal(name)} =>"} #{type}" }.join(", ")} }"

        # Symbol#inspect would depend on the machine's locale.
        def literal(symbol) = plain?(symbol) ? ":#{symbol}" : ":#{symbol.name.dump}"
        def plain?(symbol) = symbol.match?(/\A[a-zA-Z_][a-zA-Z\d_]*\z/)

        # The name of what a flow's rules see of another module's aggregate: `_Passes_Pass`.
        def sight_name(kind) = "_#{kind.to_s.gsub("::", "_")}"

        def short(named) = named.to_s.delete_prefix("#{@module}::")

        def block(opening, lines) = [opening, *lines.map { |line| line.empty? ? line : "  #{line}" }, "end"]
      end
    end
  end
end
