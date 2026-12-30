# frozen_string_literal: true

require_relative "rules"
require_relative "steps"

module Pinky
  module Internal
    module TLA
      module Conformance
        # The postcondition of each operation, Board_ensures(before, after, id, …), held against every accepted call of the code: an action can have the
        # same mistake as the code, and then only this shows it (RFC 0016, "Conformance"). RuleForm says which forms are compared.
        #
        #   Prover::Solver.open { |solver| TLA::Conformance::Ensures.of(spec, modules, folder: "spec", solver:) } # a Rules::Row for each
        class Ensures
          STATES = %w[before after].freeze
          NOTES = {
            never_false: "no records and no input at all break it, so it checks nothing",
            premise_never_true: "what it says before a => is never true of an accepted call, so it checks nothing there",
            untold: "Pinky can't tell whether it checks anything"
          }.freeze
          private_constant :STATES, :NOTES

          # Raises NoAnswer for a spec that connects in another way than Pinky works out.
          def self.of(spec, modules, folder:, solver:)
            Connection.new(spec, modules).asked(folder)
            new(spec, modules, solver).rows
          end

          def initialize(spec, modules, solver)
            @root = spec.root
            @contents = Contents.of(spec)
            @text = Contents::Text.new(spec)
            @code = Code.new(spec, modules)
            @form = RuleForm.new(@text, {})
            @steps = Steps.new(spec, solver)
          end

          # The name decides, also for one that isn't written as a postcondition can be. Without parameters it is a rule.
          def rows
            @contents.items.select { |item| item.name.end_with?("_ensures") }.filter_map do |item|
              definition = @text.definitions.find { |one| one.name == item.name && @text.unit(one).name == item.unit }
              compare(item, definition) if definition&.parameters&.any?
            end
          end

          private

          def row(item, status, reasons, found = nil)
            nothing = found ? found.checks_nothing : :untold
            note = NOTES.fetch(nothing) if status == :done && nothing
            Rules::Row.new(name: item.name, unit: item.unit, status:, reasons:, notes: [note].compact, checks_nothing: nothing, rests_on: found&.rests_on.to_a, line: item.line, paths: found&.paths.to_i)
          end

          def compare(item, definition)
            left = item.marks.select { |mark| mark.word == "NotFollowed" }
            return row(item, :open, left.map { |mark| "a person still has to write #{mark}" }) if left.any?
            return row(item, :design_only, item.marks.map(&:to_s)) if item.marks.any?
            return row(item, :open, ["a postcondition is about a call: write it in #{@root.name}.tla"]) unless @text.own?(@text.unit(definition), except: "#{@root.name}Requirements")

            return row(item, :open, ["it is a value, and neither true nor false"]) if @text.truth?(definition) == false

            name = item.name.delete_suffix("_ensures")
            return row(item, :open, ["Pinky can't compare the postcondition of a flow yet (#182)"]) if @code.flows.include?(name)

            operation = @code.operations[name] or return row(item, :not_built, ["no operation and no flow #{name} in the app"])
            other = other_parameters(definition, operation) and return row(item, :open, [other])

            id = definition.parameters.find { |one| plain(one) == operation.id_name }.to_s
            kind = operation.aggregate
            @form.check_postcondition(definition, id, [*kind.fields.map(&:name), *kind.machine&.name].map(&:to_s))
            found = @steps.follow(operation, [check(definition, operation)]).fetch(0)
            row(item, found.reasons.any? ? :open : :done, found.reasons, found)
          rescue RuleForm::Unlisted => e
            row(item, e.status, ["#{e.message} (#{e.unit}.tla:#{e.line})"])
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
            holds = lambda do |evaluator, step|
              asked = definition.parameters.drop(2).to_h { |one| [one, plain(one) == operation.id_name ? step.id : step.values.fetch(plain(one))] }
              evaluator.evaluate(definition.body, given: { "before" => step.before, "after" => step.after, **asked })
            end
            Steps::Check.new(premises: Tally.premises(@text, definition.body, @text.unit(definition)), holds:)
          end
        end
      end
    end
  end
end
