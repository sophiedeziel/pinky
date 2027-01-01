# frozen_string_literal: true

require "pinky/internal/slice"

module Pinky
  module Internal
    module TLA
      module Conformance
        # What each part of a flow is given in its action, compared with what the code gives it, by reading both (RFC 0016, "Flows"):
        # the state that the parts before it left, each input from the caller or from an earlier part's answer, and the new value of
        # each variable. The spec is read through the LETs of the action. A flow has no code between its parts, so where these agree
        # and each part does what its operation does, the flow does what its action says.
        #
        #   Arguments.new(text, root, code).differences(action, found) # [] when each part gets what the code gives it
        class Arguments
          # What a part gets, read from the spec or made from the code. `form` is :state (a variable), :input (a parameter of the action, by
          # its name), :any (what the action binds with \E: any value), :call (a definition, given `parts`), :number, :text, or :unread for
          # anything else. `labels` name the parts of a call made from the code, and `line` is where one read from the spec is.
          Value = Data.define(:form, :name, :parts, :labels, :line) do
            # @implements Value

            def initialize(form:, name: "", parts: [], labels: [], line: nil) = super

            # The same value, wherever it is written.
            def same?(other) = form == other.form && name == other.name && parts.size == other.parts.size && parts.each_with_index.all? { |one, at| one.same?(other.parts.fetch(at)) }
          end

          def initialize(text, root, code)
            @text = text
            @root = root
            @code = code
          end

          # Each difference, in words. `found` is the flow's Slice::Flow, and `action` its definition in the spec. Only the parts whose
          # records the spec has are compared: what the others answer is any value.
          def differences(action, found)
            @lets = {}
            @bound = []
            @parameters = action.parameters
            @said = {}
            conjuncts = flat(action.body)
            expected = made(found)
            asked = conjuncts.select { |one| one.form == :call && one.value.to_s.end_with?("_allowed") }
            names = asked.map { |one| @code.from_spec(one.value.to_s).delete_suffix("_allowed") }
            ours = expected.keys.map { |at| called(found, at) }
            return ["the code runs #{listed(ours)}, and the spec asks #{listed(names)}"] if names != ours

            given = expected.keys.each_with_index.flat_map { |at, place| differ(read(asked.fetch(place)), allowed(found, at, expected.fetch(at)), "#{called(found, at)}_allowed") }
            (given + keeps(found, conjuncts, expected) + ends(found, conjuncts, expected)).uniq
          end

          private

          def called(found, at) = @code.called(found.parts.fetch(at).operation)
          def listed(names) = names.empty? ? "nothing" : names.join(", ")
          def plain(name) = name.sub(/__\d+\z/, "")

          # The conditions of the action, with the LETs and the names that \E binds on the way.
          def flat(body)
            case body.form
            when :let
              body.definitions.each { |one| @lets[one.name] = one.body if one.parameters.empty? }
              flat(body.parts.fetch(0))
            when :exists
              @bound << body.value.to_s
              flat(body.parts.fetch(1))
            when :operator then body.value == "/\\" ? body.parts.flat_map { |part| flat(part) } : [body]
            else [body]
            end
          end

          # What the spec gives, through the LETs.
          def read(expression, seen = [])
            name = expression.value.to_s
            line = expression.line
            case expression.form
            when :call
              return read(@lets.fetch(name), [*seen, name]) if expression.parts.empty? && @lets.key?(name) && !seen.include?(name)

              Value.new(form: :call, name: @code.from_spec(name), parts: expression.parts.map { |part| read(part, seen) }, line:)
            when :variable then Value.new(form: :state, name:, line:)
            when :parameter
              return Value.new(form: :any, line:) if @bound.include?(name)

              @parameters.include?(name) ? Value.new(form: :input, name: plain(name), line:) : Value.new(form: :unread, line:)
            when :number, :text then Value.new(form: expression.form, name:, line:)
            else Value.new(form: :unread, line:)
            end
          end

          # What the code gives each part whose records the spec has, by its place in the flow: its state, its id and its inputs.
          def made(found)
            # escape: an empty hash doesn't say what it will hold.
            states = {} #: Hash[singleton(Aggregate), Value]
            # escape: an empty hash doesn't say what it will hold.
            given = {} #: Hash[Integer, Array[Value]]
            found.parts.each_with_index do |part, at|
              operation = part.operation
              next unless @code.held.include?(operation.aggregate)

              state = states[operation.aggregate] || Value.new(form: :state, name: variable(operation.aggregate))
              id = operation.verb == :creates ? Value.new(form: :input, name: found.flow.parts.fetch(at).id_name.name) : value(found, given, part.takes.fetch(operation.id_name))
              given[at] = [state, id, *operation.input.fields.map { |field| value(found, given, part.takes.fetch(field.name)) }]
              states[operation.aggregate] = after(found, at, given.fetch(at)) unless operation.verb == :reads
            end
            given
          end

          def variable(kind) = @code.kinds.key(kind).to_s

          def value(found, given, source)
            return Value.new(form: :input, name: source.name.name) if source.is_a?(Slice::Given)

            at = source.at
            arguments = given[at] or return Value.new(form: :any)
            operation = found.parts.fetch(at).operation
            return Value.new(form: :input, name: found.flow.parts.fetch(at).id_name.name) if source.name == operation.id_name

            call(found, at, "#{called(found, at)}_#{source.name}", arguments, "what #{@code.in_spec(called(found, at))} answers as #{source.name}")
          end

          def after(found, at, arguments) = call(found, at, "#{called(found, at)}_after", arguments, "the #{variable(found.parts.fetch(at).operation.aggregate)} that #{@code.in_spec(called(found, at))} leaves")
          def allowed(found, at, arguments) = call(found, at, "#{called(found, at)}_allowed", arguments)

          # A call of a part's definition. What the spec's definition takes after the part's own values is left open.
          def call(found, at, name, arguments, said = nil)
            operation = found.parts.fetch(at).operation
            labels = ["its state", "its id #{operation.id_name}", *operation.input.fields.map { |field| field.name.to_s }]
            opens = [((@text.find(@root, name) || @text.find(@root, @code.in_spec(name)))&.parameters&.size || 0) - arguments.size, 0].max
            @said[name] = said if said
            Value.new(form: :call, name:, parts: [*arguments, *Array.new(opens) { Value.new(form: :any) }], labels: [*labels, *Array.new(opens, "a value it leaves open")])
          end

          # The first place where what the spec gives differs, in words.
          def differ(theirs, ours, where)
            return [] if theirs.same?(ours)
            if theirs.form == :call && ours.form == :call && theirs.name == ours.name && theirs.parts.size == ours.parts.size
              return theirs.parts.each_with_index.flat_map { |one, at| differ(one, ours.parts.fetch(at), "#{ours.name} gets for #{ours.labels.fetch(at)}") }
            end

            at = "#{@root.name}.tla:#{theirs.line}"
            subject, _, label = @code.in_spec(where).partition(" gets for ")
            if theirs.form == :unread
              what = label.empty? ? "the new value of #{subject.delete_suffix("'")}" : "what #{subject} gets for #{label}"
              return ["Pinky can't read #{what} (#{at}): write it as the export does, with a LET for each state and answer"]
            end
            return ["#{subject} is #{said(theirs)} (#{at}), and the code gives #{said(ours)}"] if label.empty?

            ["#{subject} gets #{said(theirs)} for #{label} (#{at}), and the code gives it #{said(ours)}"]
          end

          def said(value)
            case value.form
            when :state then value.name
            when :input then "the flow's input #{value.name}"
            when :any then "any value"
            when :number then value.name
            when :text then "\"#{value.name}\""
            else @said.fetch(value.name) { @code.in_spec(value.name).then { |name| name.end_with?("_after") ? "what #{name.delete_suffix("_after")} leaves" : "what #{name} gives" } }
            end
          end

          # Each X_keeps, given the state before the part, what it leaves and its values.
          def keeps(found, conjuncts, expected)
            theirs = conjuncts.select { |one| one.form == :call && one.value.to_s.end_with?("_keeps") }.group_by { |one| one.value.to_s }
            expected.flat_map do |at, arguments|
              name = "#{called(found, at)}_keeps"
              one = theirs[name]&.shift or next []
              ours = call(found, at, name, [arguments.fetch(0), after(found, at, arguments), *arguments.drop(1)])
              differ(read(one), ours.with(labels: ["its state", "the state it leaves", *ours.labels.drop(1)]), name)
            end
          end

          # The new value of each variable: what the last part that changes it leaves, or the variable itself.
          def ends(found, conjuncts, expected)
            last = expected.reject { |at, _| found.parts.fetch(at).operation.verb == :reads }.to_h { |at, arguments| [found.parts.fetch(at).operation.aggregate, after(found, at, arguments)] }
            @code.kinds.filter_map do |name, kind|
              set = conjuncts.find { |one| one.form == :operator && one.value == "=" && one.parts.fetch(0).form == :primed && one.parts.fetch(0).value == name }
              ours = (kind && last[kind]) || Value.new(form: :state, name:)
              next differ(read(set.parts.fetch(1)), ours, "#{name}'") if set
              next "the spec doesn't say what #{name} becomes, and the code changes it" if kind && last[kind]
            end.flatten
          end
        end
      end
    end
  end
end
