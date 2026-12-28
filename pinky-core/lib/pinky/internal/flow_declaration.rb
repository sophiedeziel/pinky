# frozen_string_literal: true

module Pinky
  module Internal
    # Whether a flow is declared whole, and what follows from its parts: the input it asks for, and how its rules see each
    # aggregate. Its lines, and the modules of its parts, may come in any order, so this runs once the flow is used.
    class FlowDeclaration
      # What a flow is once its parts fit together. `input` is the class of the flow's own input. `sights` says, for each
      # aggregate under its id's name without `_id`, what the flow's rules see of it.
      Plan = Data.define(:input, :sights)

      # What a flow's rules see of one aggregate (RFC 0004, "Between modules"): the whole state of one of the flow's own
      # module, or else what the exposed reads of its module answer, given by `shape`. With no such read, `reads` is
      # empty and the rules see nothing of it.
      Sight = Data.define(:reads, :shape) do
        # @implements Sight

        def own? = reads.nil?

        # Whether the rules see nothing of it.
        def hidden? = !own? && shape.nil?

        # The aggregate as the rules see it, or nil when it doesn't exist.
        def of(state)
          reads = self.reads
          shape = self.shape
          return state if reads.nil? || shape.nil? || state.nil?

          answered = reads.map { |read| Answers.read(read, state, read.answers) }.reduce { |all, one| all.merge(one) }
          shape.new(**answered)
        end
      end

      def self.check(flow) = new(flow).check

      def initialize(flow)
        @flow = flow
      end

      # Raises ArgumentError at the first thing that is missing or doesn't fit.
      def check
        fail_with "has no part", "add part, with each operation it runs in order." if @flow.parts.empty?

        @flow.parts.each { |part| check_part(part) }
        plan = Plan.new(input: Input.of(@flow, input_fields), sights: sights.freeze)
        @flow.postconditions.each { |rule| check_rule(rule, plan) }
        plan
      end

      private

      # A part is an operation of the flow's own module, or one that its own module exposes to flows (RFC 0004, "Between modules").
      def check_part(part)
        operation = part.operation
        Declaration.check(operation)
        return if home_of(operation).equal?(home_of(@flow))

        home = pinky_module(operation) or
          fail_with "has a part #{operation}, of #{home_of(operation)}, which is not a Pinky module",
                    "put #{operation} in a module with extend Pinky::Module, and expose it to flows."
        name = Names.snake(short(operation))
        return if home.exposes(to: :flows).include?(name)

        says, write = if home.exposes.include?(name)
                        ["exposes to everyone, not to flows", "move :#{name} to exposes …, to: :flows"]
                      else
                        ["doesn't expose to flows", "write exposes :#{name}, to: :flows"]
                      end
        fail_with "has a part #{operation}, which #{home} #{says}",
                  "#{write} in #{home}: only an operation exposed to flows may be part of another module's flow."
      end

      # A rule is given the aggregates before, after, and the input. One that names an aggregate it may not see is
      # refused here, as far as Ruby shows the names its block calls; the rule raises if it gets there anyway.
      def check_rule(rule, plan)
        if rule.condition.parameters.count { |kind, _| %i[req opt].include?(kind) } > 3
          fail_with "gives 3 values to the block of #{rule.sentence.inspect}, which asks for more",
                    "write ensures(\"…\") { |before, after, input| … }."
        end

        hidden = plan.sights.select { |_, sight| sight.hidden? }.keys & called_in(rule.condition)
        return if hidden.empty?

        fail_with "says #{rule.sentence.inspect} about #{hidden.first}, of another module that exposes no read of it",
                  "expose a read of it in its module: a flow's rules see another module's aggregates only through what its exposed reads answer."
      end

      # The names a block calls on its before or after, as `after.voucher` (RFC 0004, "Between modules"). A call on the
      # input, on another value or in a nested block may be any method of it, so it isn't counted. Only CRuby lets its
      # instructions be read, so only CRuby refuses such a rule here: elsewhere this finds no name, and the rule raises
      # when it asks for the aggregate (Seen, in FlowRun).
      def called_in(block)
        return [] unless defined?(RubyVM::InstructionSequence)

        code = RubyVM::InstructionSequence.of(block).to_a
        # The block reads a local by its place counted from the end of its locals, past the 3 slots of its frame. Before
        # and after are its first two values, however it names them: `_1`, `_2`, and from Ruby 3.4 `it`. Before 3.4, `it`
        # is a method call like any other. This layout is known on CRuby 3.3.4, 3.3.6, 3.4.4, 3.4.5, 3.4.12 and 4.0.9.
        locals = code[10].size
        given = block.parameters.count { |kind, _| %i[req opt].include?(kind) }.clamp(0, 2)
        calls_in(code.last, Array.new(given) { |place| locals - place + 2 })
      end

      # In a block's own instructions, a call on before or after reads that local, then sends a Hash with the method's
      # name.
      def calls_in(code, receivers)
        code.each_cons(2).filter_map do |read, call|
          next unless read.is_a?(Array) && call.is_a?(Array)

          op, place, level = read
          next unless (op == :getlocal_WC_0 || (op == :getlocal && level == 0)) && receivers.include?(place)

          send = call.find { |operand| operand.is_a?(Hash) }
          name = send[:mid] if send.is_a?(Hash)
          name if name.is_a?(Symbol)
        end
      end

      # What no earlier part answered, in the order the parts need it. Two parts that ask for the same name get the same
      # value, so they must agree on what it is. A `Pinky::Id` input takes the id of another part's aggregate, so a guard
      # can compare the two ids, and a part that reads an aggregate shares its id as one that changes it does (#136, #137).
      def input_fields
        # escape: an empty list doesn't say what it will hold.
        answered = [] #: Array[Symbol]
        # escape: as for answered.
        fields = {} #: Hash[Symbol, Field]
        @flow.parts.each do |part|
          check_new_id(part, answered, fields)
          part.needs.each do |field|
            ours = part.ours(field.name)
            next if answered.include?(ours)

            take(fields, field.with(name: ours), part)
          end
          answered.concat(answers_of(part))
        end
        fields.values
      end

      # Two parts that each create an aggregate under the same name would leave one of them unnamed in the answer.
      def check_new_id(part, answered, fields)
        name = part.id_name
        return unless part.operation.verb == :creates && (answered.include?(name) || fields.key?(name))

        fail_with "has two parts that answer #{name}", "rename one with #{part.operation.id_name}: :another_name."
      end

      def take(fields, field, part)
        known = fields[field.name]
        return fields[field.name] = field unless known

        one = one_value(known, field)
        return fields[field.name] = one if one

        fail_with "asks for #{field.name} twice, of two kinds: #{part.operation} takes it otherwise than an earlier part",
                  rename_step(known, field, part)
      end

      # A rename makes the flow take two values, so it is offered only as that. Two aggregates' ids are always two.
      def rename_step(known, field, part)
        theirs = part.renames.key(field.name) || field.name
        if known.kind && field.kind
          return "rename one of them, such as #{theirs}: :another_name: they are two aggregates, so the flow takes two " \
                 "separate values."
        end

        "if both parts mean one value, give it the same type and limits in both. If they mean two, rename one, such as " \
          "#{theirs}: :another_name, and the flow takes two separate values."
      end

      # The one field that two declarations of a name make, or nil when no value fits both as declared. Only an
      # operation's own id has a kind, its aggregate, so beside a plain id it is the one that is kept.
      def one_value(known, field)
        return known if known == field
        return unless known.type == Id && field.type == Id
        return known unless field.kind

        field unless known.kind
      end

      # The flow's names for what a part answers: the id of its aggregate, unless it reads, then its own answers.
      def answers_of(part)
        operation = part.operation
        names = operation.answers.keys
        (operation.verb == :reads ? names : [operation.id_name, *names]).map { |name| part.ours(name) }
      end

      def sights
        @flow.parts.to_h do |part|
          [part.aggregate_name, sight(part.operation.aggregate)]
        end
      end

      def sight(kind)
        home = home_of(kind)
        return Sight.new(reads: nil, shape: nil) if home.equal?(home_of(@flow))

        reads = exposed_reads(pinky_module(kind), kind)
        names = reads.flat_map { |read| read.answers.keys }.uniq
        Sight.new(reads:, shape: (Data.define(*names) if names.any?))
      end

      def exposed_reads(home, kind)
        return [] unless home

        home.exposes.filter_map do |name|
          # escape: the module finds what a name stands for in a private method, as its calls do.
          found = home.__send__(:operation, name) #: singleton(Operation) | singleton(Listing) | singleton(Flow)
          found if found < Operation && found.verb == :reads && found.aggregate == kind
        end
      end

      # The Pinky module that a class is defined in, or nil.
      def pinky_module(named)
        home = home_of(named)
        # escape: Steep doesn't narrow a Ruby module by the module it extends.
        home.is_a?(Pinky::Module) ? (_ = home) : nil
      end

      # The Ruby module that a class is defined in, by its name.
      def home_of(named) = Object.const_get(named_of(named).rpartition("::").first.then { |home| home.empty? ? "Object" : home })

      def short(named) = named_of(named).split("::").last.to_s

      def named_of(named)
        named.name or fail_with "has a part with no name", "give each class a name: its module is known by it."
      end

      def fail_with(problem, next_step) = Internal.misdeclared("#{@flow} #{problem}", next_step)
    end
  end
end
