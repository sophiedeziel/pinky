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
        # For a flow that load_app didn't load, or that got a part since (RFC 0036).
        Circle.check(Circle.named_flows, Layout.loaded || Dir.pwd, around: @flow)
        plan = Plan.new(input: Input.of(@flow, input_fields), sights: sights.freeze)
        @flow.postconditions.each { |rule| check_rule(rule, plan) }
        plan
      end

      private

      # A part is an operation of the flow's own module, or one that its own module exposes to flows (RFC 0004, "Between modules").
      def check_part(part)
        operation = part.operation
        Declaration.check(operation)
        check_renames(part)
        return if home_of(operation).equal?(home_of(@flow))

        home = pinky_module(operation) or
          fail_with "has a part #{operation}, of #{home_of(operation)}, which is not a Pinky module",
                    "put #{operation} in a module with extend Pinky::BoundedContext, and expose it to flows."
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

      # Its names are known only now: the lines of the part's operation may come in any order.
      def check_renames(part)
        names = part.names
        wrong = part.renames.keys.find { |theirs| !names.include?(theirs) } or return

        # The whole pair: Ruby reads `rides:` alone as shorthand, which takes the next line for its value.
        meant = Names.closest(wrong, names - part.renames.keys)
        pair = "write #{meant}: #{part.renames[wrong].inspect} if that is what you meant, or " if meant
        fail_with "renames #{wrong.inspect}, which #{part.operation} neither takes nor answers",
                  "#{pair}rename one of its own names: #{names.join(", ")}."
      end

      # A rule is given the aggregates before, after, and the input. One that names an aggregate it may not see is
      # refused here, as far as Ruby shows the names its block calls; the rule raises if it gets there anyway.
      def check_rule(rule, plan)
        if rule.condition.parameters.count { |kind, _| %i[req opt].include?(kind) } > 3
          fail_with "gives 3 values to the block of #{rule.sentence.inspect}, which asks for more",
                    "write ensures(\"…\") { |before, after, input| … }."
        end

        called = called_in(rule.condition)
        hidden = plan.sights.select { |_, sight| sight.hidden? }.keys & called.map(&:first)
        return if hidden.empty?

        name = hidden.first
        helper = " If #{name} is a method of something else there, such as a helper, give it another name." if called.include?([name, true])
        fail_with "says #{rule.sentence.inspect} about #{name}, of another module that exposes no read of it",
                  "expose a read of it in its module: a flow's rules see another module's aggregates only through what its exposed reads answer.#{helper}"
      end

      # The names a block calls on its before or after, as `after.voucher` (RFC 0004, "Between modules"). A call on the
      # input, on another value or in a nested block may be any method of it, so it isn't counted. Only CRuby lets its
      # instructions be read, so only CRuby refuses such a rule here: elsewhere this finds no name, and the rule raises
      # when it asks for the aggregate (Seen, in FlowRun). Each comes with whether the call has arguments: before or after may
      # then be one of them.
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
      # name. In `Help.label(after)` too, where after is only given: that one is left out.
      def calls_in(code, receivers)
        elsewhere = calls_elsewhere(code)
        code.each_cons(2).filter_map do |read, call|
          next unless read.is_a?(Array) && call.is_a?(Array)

          op, place, level = read
          next unless (op == :getlocal_WC_0 || (op == :getlocal && level == 0)) && receivers.include?(place)

          send = call.find { |operand| operand.is_a?(Hash) }
          next unless send.is_a?(Hash) && elsewhere.none? { |one| one.equal?(call) }

          name = send[:mid]
          [name, given_to(send).positive?] if name.is_a?(Symbol)
        end
      end

      # The calls that are surely on a constant or on self, as `Help.label(after)` is (#338). It follows what each instruction
      # leaves for the next ones. A jump, or an instruction that isn't here, makes all of that unknown, and a call on
      # something unknown isn't one of these.
      def calls_elsewhere(code)
        # escape: an empty list doesn't say what it will hold.
        left = [] #: Array[Symbol]
        code.select do |line|
          # The number of a line, or an event for a debugger.
          next if line.is_a?(Integer) || (line.is_a?(Symbol) && line.start_with?("RUBY_EVENT_"))

          op, send = line if line.is_a?(Array)
          case op
          when :opt_getconstant_path, :putself then left << :elsewhere
          when :getlocal, :getlocal_WC_0, :getlocal_WC_1, :putobject, :putobject_INT2FIX_0_, :putobject_INT2FIX_1_, :putnil, :putstring, :putchilledstring
            left << :unknown
          when :opt_send_without_block, :send
            # With * or &, how many it takes isn't told.
            on = left.pop(given_to(send) + 1) if (send[:flag] & 3).zero? && left.size > given_to(send)
            left.clear unless on
            left << :unknown
            next on&.first == :elsewhere
          else left.clear
          end
          false
        end
      end

      # How many arguments a call is given, by place and by name.
      def given_to(send) = send.fetch(:orig_argc) + send.fetch(:kw_arg, []).size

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
          answered.concat(part.answers)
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
        Sight.new(reads:, shape: (shape(kind, reads, names) if names.any?))
      end

      # What the rules see in place of the state: the answers, and an error that says so for anything else of the aggregate.
      # What the aggregate doesn't have either stays Ruby's own error.
      def shape(kind, reads, names)
        step = method(:answer_step)
        Data.define(*names) do
          define_method(:method_missing) do |name, *arguments, &block|
            # escape: every object has a method_missing, but Ruby's own signatures leave it out.
            next super(name, *arguments, &block) unless kind.method_defined?(name) # steep:ignore UnexpectedSuper

            Kernel.raise Violation, "a flow's rule asked for #{name} of #{kind}, of another module, and no read that it exposes to " \
                                    "everyone answers that.\n" \
                                    "Next: #{step.call(kind, name, reads.join(" or "))} A flow's rules see another module's aggregates " \
                                    "only through what those reads answer, and a listing isn't one."
          end
        end
      end

      # How a read comes to answer `name`. One of the aggregate's own methods may give true or false, which no read can answer.
      def answer_step(kind, name, reads)
        return "add #{name} to the answers of #{reads}." if [*kind.fields.map(&:name), kind.machine&.name].include?(name)

        typed = " If it gives a whole number, a text or an id, you can add it with its type instead, such as #{name}: Integer." \
          if name.match?(/[[:word:]]\z/) && kind.instance_method(name).arity.zero?
        "add the values that #{name} comes from to the answers of #{reads}, and work it out from them in the rule.#{typed}"
      end

      def exposed_reads(home, kind)
        return [] unless home

        home.exposes.filter_map do |name|
          # escape: the module finds what a name stands for in a private method, as its calls do.
          found = home.__send__(:_operation, name) #: singleton(Operation) | singleton(Listing) | singleton(Flow)
          found if found < Operation && found.verb == :reads && found.aggregate == kind
        end
      end

      # The Pinky module that a class is defined in, or nil.
      def pinky_module(named)
        home = home_of(named)
        # escape: Steep doesn't narrow a Ruby module by the module it extends.
        home.is_a?(Pinky::BoundedContext) ? (_ = home) : nil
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
