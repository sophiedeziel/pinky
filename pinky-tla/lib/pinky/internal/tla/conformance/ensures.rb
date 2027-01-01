# frozen_string_literal: true

require_relative "rules"

module Pinky
  module Internal
    module TLA
      module Conformance
        # The postcondition of each operation, Board_ensures(before, after, id, …), held against every accepted call of the code: an action can have the
        # same mistake as the code, and then only this shows it (RFC 0016, "Conformance"). RuleForm says which forms are compared.
        # Promises has the rows.
        class Ensures
          STATES = %w[before after].freeze
          NOTES = {
            never_false: "no records and no input at all break it, so it checks nothing",
            premise_never_true: "what it says before a => is never true of an accepted call, so it checks nothing there",
            untold: "Pinky can't tell whether it checks anything"
          }.freeze
          private_constant :STATES, :NOTES

          # With `across` (Across), the postcondition of a flow is compared one step at a time by real calls. Without it, it is open.
          def initialize(spec, modules, solver, steps, across: nil)
            @across = across
            @root = spec.root
            @contents = Contents.of(spec)
            @text = Contents::Text.new(spec)
            @code = Code.new(spec, modules)
            @form = RuleForm.new(@text, {})
            @solver = solver
            @steps = steps
          end

          # A Rules::Row for each, or what gives it once the operations have been followed.
          #
          # The name decides, also for one that isn't written as a postcondition can be. Without parameters it is a rule.
          def asked
            # Another spec's postconditions are compared in that spec.
            @contents.items.select { |item| item.name.end_with?("_ensures") && item.uses != [:other] }.filter_map do |item|
              definition = @text.definitions.find { |one| one.name == item.name && @text.unit(one).name == item.unit }
              compare(item, definition) if definition&.parameters&.any?
            end
          end

          private

          def row(item, status, reasons, nothing: :untold, rests_on: [], paths: 0)
            note = NOTES.fetch(nothing) if %i[done searched].include?(status) && nothing
            Rules::Row.new(name: item.name, unit: item.unit, status:, reasons:, notes: [note].compact, checks_nothing: nothing, rests_on:, line: item.line, paths:)
          end

          def compare(item, definition)
            left = item.marks.select { |mark| mark.word == "NotFollowed" }
            return row(item, :open, left.map { |mark| "a person still has to write #{mark}" }) if left.any?
            return row(item, :design_only, item.marks.map(&:to_s)) if item.marks.any?
            return row(item, :open, ["a postcondition is about a call: write it in #{@root.name}.tla"]) unless @text.own?(@text.unit(definition), except: "#{@root.name}Requirements")

            return row(item, :open, ["it is a value, and neither true nor false"]) if @text.truth?(definition) == false

            name = item.name.delete_suffix("_ensures")
            return flow(item, definition, name) if @code.flows.include?(name)

            operation = @code.operations[name] or return row(item, :not_built, ["no operation and no flow #{name} in the app"])
            other = other_parameters(definition, operation) and return row(item, :open, [other])

            id = definition.parameters.find { |one| plain(one) == operation.id_name }.to_s
            kind = operation.aggregate
            @form.check_postcondition(definition, id, [*kind.fields.map(&:name), *kind.machine&.name].map(&:to_s))
            check = check(definition, operation)
            @steps.ask(operation, check)
            -> { found(item, operation, check) }
          rescue RuleForm::Unlisted => e
            row(item, e.status, ["#{e.message} (#{e.unit}.tla:#{e.line})"])
          end

          # A flow's postcondition, asked of each call of the flow that gets through, from each start state of the module.
          def flow(item, definition, name)
            across = @across or return row(item, :open, ["Pinky compares the postcondition of a flow by real calls only, and none were given"])
            flow = @code.writers.find { |one| one < Pinky::Flow && @code.called(one) == name } or return row(item, :open, ["nobody can call #{name}, so no call of it was tried"])

            across.ensures(item, definition, flow)
          end

          def found(item, operation, check)
            created = operation.verb == :creates
            rests_on = @steps.rests_on(operation.aggregate, created:)
            reasons = check.tally.reasons.uniq
            reasons << "no call got through, so nothing was compared" if reasons.empty? && !check.tally.seen?
            nothing = -> { @steps.checks_nothing(operation.aggregate, check, inputs: operation.input.fields, created:) }
            open = row(item, :open, reasons, rests_on:, paths: @steps.paths(operation))
            # Real calls, when it is open only because nobody can tell.
            found = @steps.search(operation.aggregate, [operation], check) if check.tally.untold?
            return Rules::Row.searched(open, found) { nothing.call.then { |why| [row(item, :searched, [], nothing: why).notes, why] } } if found
            return open if reasons.any?

            row(item, :done, [], nothing: nothing.call, rests_on:, paths: @steps.paths(operation))
          end

          # The names say what each one is, as for an action. Read by their places, before and after could be the other way round.
          def other_parameters(definition, operation)
            return "it takes #{definition.parameters.first(2).join(", ")} first, and the states before and after come first: write #{definition.name}(before, after, …)" if definition.parameters.first(2) != STATES

            theirs = definition.parameters.drop(2).map { |one| plain(one) }
            ours = [operation.id_name, *operation.input.fields.map(&:name)]
            "the spec takes #{theirs.join(", ")}, and the code takes #{ours.join(", ")}, so nothing was compared" if theirs.sort != ours.sort
          end

          # A name that TLA+ has already gets a number: capacity__2.
          def plain(name) = name.sub(/__\d+\z/, "").to_sym

          def check(definition, operation)
            unit = @text.unit(definition)
            holds = lambda do |evaluator, step|
              asked = definition.parameters.drop(2).to_h { |one| [one, plain(one) == operation.id_name ? step.id : step.values.fetch(plain(one))] }
              evaluator.evaluate(definition.body, unit: unit.name, given: { "before" => step.before, "after" => step.after, **asked })
            end
            Steps::Check.new(tally: Tally.new(@solver, Tally.premises(@text, definition.body, unit)), holds:)
          end
        end
      end
    end
  end
end
