# frozen_string_literal: true

require "pinky"

module Pinky
  module Internal
    # The part of an app that concerns one aggregate (RFC 0016, "Exporting a slice"): what writes it, the rules about it,
    # and what those writers need. It is read from the declarations, and no code of the app runs for it.
    #
    # `aggregates` are those inside: the aggregate it starts from, and every other one of the same module that a flow of the
    # slice reads or writes. `operations` are those that write one of them, and the reads of one that are a part of any flow
    # of the app: the spec of the module that declares such a flow uses the read from this one, also when the flow itself
    # isn't in this slice. `flows` are those that write one of them, whichever module declares them, and those of this module that
    # read one and write only other modules' aggregates: a flow is in the spec of the module that declares it (RFC 0016,
    # "Flows"), and no other slice of the module would have such a flow. `outside` is the boundary: the aggregates of other
    # modules that these flows touch. Nothing is followed further from there.
    #
    # Left out are a flow that writes nothing, and another module's flow that only reads what is inside.
    #
    # Each list is in the order of the names, so the order in which an app's files are loaded doesn't show. Any other read,
    # and a listing, changes no state and is left out.
    #
    # `links` has, for each operation that is a part of any flow of the app, what other parts have to do with it.
    #
    # `require "pinky"` doesn't load it: an app in production doesn't need it.
    Slice = Data.define(:aggregate, :aggregates, :operations, :flows, :outside, :links) do
      # @implements Slice

      # The slice of `aggregate`. `modules` are all those of the app, since any of them may have a flow that changes it.
      def self.of(aggregate, modules) = Slice::Finder.new(modules).slice(aggregate)

      # Whether a spec of this slice has the records of `kind`: those inside, and those that the module's own flows touch.
      def holds?(kind) = aggregates.include?(kind) || outside.any? { |other| other.aggregate == kind && other.held }

      # Whether a spec of this slice has all the records that a flow of it touches. Without them, only the parts that touch
      # what it holds are there, and the flow's own rules can't be judged (RFC 0016, "Flows").
      def whole?(flow) = flow.parts.all? { |part| holds?(part.operation.aggregate) }

      # The rules of the slice, under what declares them, since a sentence alone doesn't name one (RFC 0016, "Loosening
      # it"): an aggregate's invariants and its machine, and the postconditions of an operation or a flow.
      #
      # They aren't all that a call has to keep. After each part of a flow, its aggregate's rules and its postconditions are
      # checked too (RFC 0016, "A call and a step"), and those of what is outside, held or not, aren't here: `outside` and
      # each flow's `parts` lead to them.
      def rules
        aggregates.to_h { |kind| [kind, [*kind.invariants, kind.machine].compact] }
                  .merge([*operations.map(&:operation), *flows.map(&:flow)].to_h { |on| [on, on.postconditions] })
      end
    end

    class Slice
      # An operation on an aggregate inside. `callable` is whether anyone may call it alone, and not only a flow.
      Operation = Data.define(:operation, :callable)

      # A flow of the slice. `own` is whether the slice's module declares it.
      Flow = Data.define(:flow, :own, :callable, :parts)

      # A part of a flow, in its place. `inside` is whether it acts on an aggregate inside. `takes` says where each value
      # it needs comes from, by the operation's own names, its id first.
      Part = Data.define(:operation, :inside, :takes)

      # A value that the flow's caller gives, by the flow's name for it.
      Given = Data.define(:name)

      # A value that an earlier part answers: the place of that part in the flow, from 0, and the part's own name for it.
      Answered = Data.define(:at, :name)

      # An aggregate of another module. `held` is whether a flow that the slice's module declares touches it, so that a spec
      # needs its records. Otherwise only other modules' flows reach it.
      Outside = Data.define(:aggregate, :held)

      # Between an operation and the other parts of the flows it is in: `answers` are those of its answers that a later part
      # takes in some flow, and `answered` those of its own inputs, its id among them, that an earlier part answers in one.
      Link = Data.define(:answers, :answered)

      # Finds slices in the declarations of an app.
      class Finder
        # `modules` has to be every module of the app: for one that load_app loaded, Layout.modules. Raises ArgumentError
        # when an operation or a flow in them isn't declared whole, or when a flow uses a module that isn't among them. A
        # missing module that only uses the others can't be noticed, and what its flows change is then in no slice.
        def initialize(modules)
          @modules = modules
          @operations = defined(Pinky::Operation).each { |operation| Declaration.check(operation) }
          @flows = defined(Pinky::Flow).each(&:plan)
          # escape: a module says what a name stands for in a private method, as its calls do.
          @callable = modules.flat_map { |mod| mod.exposes.map { |name| mod.__send__(:_operation, name) } }
          @flows.each { |flow| check_parts(flow) }
        end

        def slice(aggregate)
          home = home_of(aggregate)
          inside = grow([aggregate], home)
          flows = concerning(inside, home)
          own, others = flows.partition { |flow| home_of(flow) == home }
          held = touched(own)
          outside = (held | touched(others)) - inside
          Slice.new(
            aggregate:, aggregates: sorted(inside), operations: operations(inside),
            flows: flows.map { |flow| Flow.new(flow:, own: own.include?(flow), callable: @callable.include?(flow), parts: parts(flow, inside)) }.freeze,
            outside: sorted(outside).map { |kind| Outside.new(aggregate: kind, held: held.include?(kind)) }.freeze, links:
          )
        end

        private

        # The aggregates inside, with those of the same module that their flows touch, until nothing new comes.
        def grow(inside, home)
          found = inside | touched(concerning(inside, home)).select { |kind| home_of(kind) == home }
          found.size == inside.size ? inside : grow(found, home)
        end

        # The flows of the slice: those that write an aggregate inside, and the module's own that read one and write only
        # other modules'.
        def concerning(inside, home)
          @flows.select do |flow|
            written = flow.parts.map(&:operation).reject { |operation| operation.verb == :reads }.map(&:aggregate)
            next true if written.intersect?(inside)

            home_of(flow) == home && written.any? && written.none? { |kind| home_of(kind) == home } && touched([flow]).intersect?(inside)
          end
        end

        def writes?(operation, kinds) = operation.verb != :reads && kinds.include?(operation.aggregate)

        def touched(flows) = flows.flat_map { |flow| flow.parts.map { |part| part.operation.aggregate } }.uniq

        def operations(inside)
          parts = @flows.flat_map { |flow| flow.parts.map(&:operation) }
          @operations.select { |operation| writes?(operation, inside) || (inside.include?(operation.aggregate) && parts.include?(operation)) }
                     .map { |operation| Operation.new(operation:, callable: @callable.include?(operation)) }.freeze
        end

        def links
          @links ||= begin
            flows = @flows.map { |flow| parts(flow, []) }
            used = flows.flat_map do |parts|
              parts.flat_map { |part| part.takes.values.filter_map { |source| [parts.fetch(source.at).operation, source.name] if source.is_a?(Answered) } }
            end
            taken = flows.flatten.flat_map { |part| part.takes.select { |_, source| source.is_a?(Answered) }.keys.map { |name| [part.operation, name] } }
            flows.flatten.map(&:operation).uniq.to_h do |operation|
              of = ->(pairs) { pairs.filter_map { |one, name| name if one == operation }.uniq.sort.freeze }
              [operation, Link.new(answers: of.call(used), answered: of.call(taken))]
            end.freeze
          end
        end

        # Each part, with the source of what it takes.
        def parts(flow, inside)
          flow.parts.each_with_index.map do |part, at|
            earlier = flow.parts.take(at)
            takes = part.needs.to_h { |field| [field.name, source(earlier, part.ours(field.name))] }
            Part.new(operation: part.operation, inside: inside.include?(part.operation.aggregate), takes: takes.freeze)
          end.freeze
        end

        # Where the flow's value `name` comes from, as FlowRun hands the values on: the last answer under that name, or else
        # the caller.
        def source(earlier, name)
          earlier.each_with_index.reverse_each do |part, at|
            theirs = answer(part, name)
            return Answered.new(at:, name: theirs) if theirs
          end
          Given.new(name:)
        end

        # The part's own name for what it answers as `name`, or nil. An operation that changes an aggregate answers the id
        # it was given, so that id keeps its source.
        def answer(part, name)
          operation = part.operation
          names = operation.answers.keys
          names = [operation.id_name, *names] if operation.verb == :creates
          names.reverse.find { |theirs| part.ours(theirs) == name }
        end

        # The classes under `base` that the modules define, private ones too, since a flow may use an operation that nobody
        # can call.
        def defined(base)
          found = @modules.flat_map do |mod|
            # escape: only a private method of the module knows its private constants.
            mod.__send__(:_inside).select { |name| mod.const_defined?(name, false) }.map { |name| mod.const_get(name, false) }
          end
          found.select { |constant| constant.is_a?(Class) && constant < base }.uniq.sort_by(&:to_s)
        end

        def check_parts(flow)
          missing = flow.parts.map(&:operation).find { |operation| !@operations.include?(operation) } or return

          Internal.misdeclared "#{flow} has a part #{missing}, of a module that wasn't given", "give every module of the app."
        end

        # The module that a class is defined in, by its name.
        def home_of(kind)
          @modules.find { |mod| mod.name == kind.name.to_s.rpartition("::").first } or
            Internal.misdeclared "#{kind} is in no module that was given", "give every module of the app."
        end

        def sorted(kinds) = kinds.sort_by(&:to_s).freeze
      end
    end
  end
end
