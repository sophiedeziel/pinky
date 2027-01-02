# frozen_string_literal: true

require "pinky/internal/spaces"
require_relative "evaluator/values"

module Pinky
  module Internal
    module TLA
      # What an expression of a spec comes to, with real values for its constants, its variables and its parameters. It is
      # how a spec is compared with the code (RFC 0016, "Conformance").
      #
      #   evaluator = TLA::Evaluator.new(spec, constants: { "Most" => 3 })
      #   evaluator.evaluate(spec.root.definitions.first.body, before: { "count" => 1 }, after: { "count" => 2 }, given: {})
      #
      # A value is an Integer, a String, true, false, a Pinky::Id, a Values::Group for a set, or a Values::Function for a
      # function or a record.
      #
      # What it can't evaluate raises Unevaluated, and never gets a value: a part of a spec that isn't compared must not pass
      # for one that is. It refuses what TLC refuses, with these differences:
      #
      # - It has no largest number, where TLC stops above 32 bits. Len counts characters as Ruby does.
      # - It looks at every member that a quantifier or a function goes over. TLC can stop at the first one that decides, and
      #   a mistake in another one then shows only when that one comes first.
      # - The members of a set are of one kind, and so are two values that are compared. To TLC, an id is just unequal to 1.
      # - A set that is gone over has few members (Values::Group::MOST).
      # - Two kinds in one set show when the set is made only where both are known by then (Values::Group#known). Otherwise
      #   nothing shows until a member is asked for, as in {} \subseteq ({1} \cap {"a"}), where TLC stops.
      # - An EXCEPT changes something that is there. TLC only warns, and leaves the value as it was.
      #
      # As in TLC, what isn't needed isn't evaluated: the other side of an IF, what comes after a false condition of /\, and
      # a definition or an argument that nothing asks for. So a division counts only where evaluation gets to it.
      #
      # A set that `evaluate` returns isn't gone over yet. Whoever compares it, or asks for its members, can get a Values::Unclear,
      # which has no line, and has to rescue it as well as Unevaluated.
      #
      # A text that isn't valid UTF-8 is none of these values, since no field holds one: Blank raises an ArgumentError for it.
      class Evaluator
        # What isn't evaluated, the module and the line where it is, and the value that it is about, if any.
        class Unevaluated < StandardError
          attr_reader :unit, :line, :found

          def initialize(what, unit:, line:, found: nil)
            super(what)
            @unit = unit
            @line = line
            @found = found
          end
        end

        # A definition, and the module where it is written.
        Known = Data.define(:definition, :unit)

        # A definition of a LET that takes parameters, with what it can see.
        Local = Data.define(:definition, :scope)

        # What an expression can see: the variables before and after a step, what each parameter stands for, the
        # definitions of the LETs around it, what @ stands for, and the module that it is written in.
        Scope = Data.define(:before, :after, :names, :locals, :at, :unit)

        # A value that is worked out once, when something asks for it.
        class Later
          def initialize(&from)
            @from = from
          end

          def value
            from = @from or return @value

            @value = from.call
            @from = nil
            @value
          end
        end

        TEMPORAL = "it is about a whole run, and not about one state or one step"
        # What isn't evaluated on purpose, by its form or its operator.
        LEFT = {
          always: "[][…]_v: #{TEMPORAL}", eventually: "<>: #{TEMPORAL}", infinitely_often: "[]<>: #{TEMPORAL}", eventually_always: "<>[]: #{TEMPORAL}",
          leads_to: "~>: #{TEMPORAL}", weak_fairness: "WF_v(…): #{TEMPORAL}", strong_fairness: "SF_v(…): #{TEMPORAL}",
          "TLCGet" => "TLCGet, which depends on how TLC runs", "NotCompared" => "NotCompared", "NotFollowed" => "NotFollowed, which a person still has to write"
        }.freeze
        private_constant :Known, :Local, :Scope, :Later, :TEMPORAL, :LEFT

        def initialize(spec, constants: {})
          @root = spec.name
          @constants = constants
          @spec = spec
          @definitions = {}
        end

        # `expression` is one of the module `unit`, the spec's own unless it is said. `before` and `after` have the variables of a step, and `given` what the names that it doesn't
        # bind itself stand for, such as the parameters of its definition. A variable that isn't given isn't evaluated.
        def evaluate(expression, before: {}, after: {}, given: {}, unit: @root)
          names = given.transform_values { |value| Later.new { value } }
          value(expression, Scope.new(before:, after:, names:, locals: {}, at: nil, unit:))
        end

        private

        # What each name means in this module.
        def definitions(unit)
          @definitions[unit] ||= extended(@spec, @spec.modules.fetch(unit)).uniq(&:name).flat_map { |one| one.definitions.map { |found| [found.name, Known.new(definition: found, unit: one.name)] } }.to_h
        end

        # A module, with those that it EXTENDS, directly or not. They share their names, their constants and their variables. What
        # it takes through INSTANCE has others.
        def extended(spec, unit) = [unit, *unit.extends.filter_map { |name| spec.modules[name] }.flat_map { |other| extended(spec, other) }]

        def value(expression, scope)
          found(expression, scope)
        rescue Values::Unclear => e
          raise Unevaluated.new(e.message, unit: scope.unit, line: expression.line, found: e.found)
        end

        def found(expression, scope)
          parts = expression.parts
          case expression.form
          when :number, :text then literal(expression)
          when :constant then known(@constants, "constant", expression)
          when :variable then known(scope.before, "variable", expression)
          when :primed then known(scope.after, "variable after the step,", expression)
          when :parameter then known(scope.names, "name", expression).value
          when :at then (scope.at || Values.unclear("@ outside an EXCEPT")).value
          when :label then value(parts.fetch(0), scope)
          when :call then call(expression, scope)
          when :let then value(parts.fetch(0), inside(expression.definitions, scope))
          when :if then value(parts.fetch(true?(parts.fetch(0), scope) ? 1 : 2), scope)
          when :case then arm(parts, scope)
          when :all then judged(expression, scope).all?
          when :exists then judged(expression, scope).any?
          when :set then Values::Group.of(values(parts, scope))
          when :tuple then parts.empty? ? Values::Function.new({}) : Values.unclear("a tuple of variables, which is no value here")
          when :function then function(expression, scope)
          when :functions then Values::Group.functions(group(parts.fetch(0), scope), group(parts.fetch(1), scope))
          when :record then Values::Function.new(fields(expression).zip(values(parts, scope)).to_h)
          when :record_set then Values::Group.records(fields(expression).zip(parts.map { |part| group(part, scope) }).to_h)
          when :field then Values.function(value(parts.fetch(0), scope)).at(name(expression))
          when :apply then Values.function(value(parts.fetch(0), scope)).at(value(parts.fetch(1), scope))
          when :except then except(parts, scope)
          when :unchanged then unchanged?(parts.fetch(0), scope)
          when :operator then operator(name(expression), parts, scope)
          else left(expression.form, parts)
          end
        end

        def left(what, parts)
          reason = parts.first
          reason = reason&.form == :text ? ": #{reason.value}" : ""
          Values.unclear("#{LEFT.fetch(what, what.to_s)}#{reason}")
        end

        def values(parts, scope) = parts.map { |part| value(part, scope) }
        def true?(part, scope) = Values.truth(value(part, scope))
        def group(part, scope) = Values.group(value(part, scope))
        def number(part, scope) = Values.number(value(part, scope))

        def literal(expression) = expression.value.then { |value| value.is_a?(Integer) || value.is_a?(String) ? value : raise(ArgumentError, "no number and no text") }
        def name(expression) = expression.value.then { |value| value.is_a?(String) ? value : raise(ArgumentError, "a #{expression.form} without a name") }
        def fields(expression) = expression.value.then { |value| value.is_a?(Array) ? value : raise(ArgumentError, "a #{expression.form} without fields") }

        def known(values, what, expression)
          values.fetch(name(expression)) { |name| Values.unclear("the #{what} #{name}, which has no value here") }
        end

        # What a definition is given is evaluated in the scope of the call, and its body in its own.
        def call(expression, scope)
          name = name(expression)
          local = scope.locals[name]
          return local.value if local.is_a?(Later)

          given = expression.parts.map { |part| Later.new { value(part, scope) } }
          return value(local.definition.body, local.scope.with(names: local.scope.names.merge(local.definition.parameters.zip(given).to_h))) if local

          called = definitions(scope.unit).fetch(name) { Values.unclear("#{name}, a definition of another spec") }
          value(called.definition.body, scope.with(names: called.definition.parameters.zip(given).to_h, locals: {}, at: nil, unit: called.unit))
        end

        # The scope with the definitions of a LET, each of which sees those before it.
        def inside(definitions, scope)
          definitions.reduce(scope) do |seen, one|
            local = one.parameters.empty? ? Later.new { value(one.body, seen) } : Local.new(definition: one, scope: seen)
            seen.with(locals: seen.locals.merge(one.name => local))
          end
        end

        # The first arm that holds, as TLC takes it. The last part has no condition when it is OTHER's.
        def arm(parts, scope)
          *arms, last = parts.each_slice(2).to_a
          raise ArgumentError, "a CASE without an arm" unless last

          arms << last if last.size == 2
          held = arms.find { |arm| true?(arm.fetch(0), scope) }
          return value(held.fetch(1), scope) if held
          return value(last.fetch(0), scope) if last.size == 1

          Values.unclear("a CASE of which no arm holds")
        end

        # The body for each member of the set, all of them.
        def each_member(expression, scope)
          set, body = expression.parts
          raise ArgumentError, "nothing is bound" unless set && body

          group(set, scope).list.map { |member| [member, value(body, scope.with(names: scope.names.merge(name(expression) => Later.new { member })))] }
        end

        def judged(expression, scope) = each_member(expression, scope).map { |_, holds| Values.truth(holds) }
        def function(expression, scope) = Values::Function.new(each_member(expression, scope).to_h)

        # Each change starts from what those before it left.
        def except(parts, scope)
          changed, *changes = parts
          raise ArgumentError, "an EXCEPT of nothing" unless changed

          changes.reduce(value(changed, scope)) do |left, change|
            result, *path = change.parts
            raise ArgumentError, "a change without a value" unless result

            Values.changed(left, values(path, scope)) { |old| value(result, scope.with(at: Later.new { old })) }
          end
        end

        # What a name of a LET lists isn't read, and such a name isn't looked for among the definitions: a module that extends
        # this one can have another of that name.
        def unchanged?(part, scope)
          return variables(part).all? { |one| Values.same?(value(one, scope), known(scope.after, "variable after the step,", one)) } unless part.form == :call

          # A list of variables that has a name, such as vars.
          Values.unclear("UNCHANGED #{name(part)}, a name of a LET") if scope.locals.key?(name(part))
          called = definitions(scope.unit).fetch(name(part)) { |name| Values.unclear("#{name}, a definition of another spec") }
          unchanged?(called.definition.body, scope.with(names: {}, locals: {}, at: nil, unit: called.unit))
        end

        def variables(part)
          list = part.form == :tuple ? part.parts : [part]
          list.all? { |one| one.form == :variable } ? list : Values.unclear("UNCHANGED of anything but variables")
        end

        def operator(name, parts, scope)
          case name
          when "/\\" then parts.all? { |part| true?(part, scope) }
          when "\\/" then parts.any? { |part| true?(part, scope) }
          when "=>" then !true?(parts.fetch(0), scope) || true?(parts.fetch(1), scope)
          when "~" then !true?(parts.fetch(0), scope)
          when "TRUE" then true
          when "FALSE" then false
          when "=" then pair(parts, scope).then { |left, right| Values.same?(left, right) }
          when "/=" then pair(parts, scope).then { |left, right| !Values.same?(left, right) }
          when "+", "-", "*", "\\div", "%", "<", ">", "<=", ">=", ".." then arithmetic(name, parts, scope)
          when "Len" then Values.text(value(parts.fetch(0), scope)).length
          when "Blank" then Values.text(value(parts.fetch(0), scope)).strip.match?(Spaces::ONLY)
          when "DOMAIN" then Values.function(value(parts.fetch(0), scope)).domain
          when ":>" then pair(parts, scope).then { |key, value| Values::Function.new({ key => value }) }
          when "@@" then pair(parts, scope).then { |left, right| Values.function(left).over(Values.function(right)) }
          when "Sum" then Values.function(value(parts.fetch(0), scope)).values.sum { |one| Values.number(one) }
          when "TLCGet", "NotCompared", "NotFollowed" then left(name, parts)
          else sets(name, parts, scope)
          end
        end

        def pair(parts, scope)
          # escape: Steep reads a list of two things where this is a pair.
          [value(parts.fetch(0), scope), value(parts.fetch(1), scope)] #: [Values::value, Values::value]
        end

        def arithmetic(name, parts, scope)
          left = number(parts.fetch(0), scope)
          return -left if parts.size == 1

          right = number(parts.fetch(1), scope)
          case name
          when "+" then left + right
          when "-" then left - right
          when "*" then left * right
          when "<" then left < right
          when ">" then left > right
          when "<=" then left <= right
          when ">=" then left >= right
          when ".." then Values::Group.range(left, right)
          else divided(name, left, right)
          end
        end

        # Ruby and TLA+ divide differently by a number below 0, and TLC doesn't (RFC 0016, "The part of TLA+ that Pinky reads").
        def divided(name, left, right)
          Values.unclear("#{name} by a number that isn't above 0", right) unless right > 0
          name == "%" ? left % right : left / right
        end

        def sets(name, parts, scope)
          case name
          when "\\in" then member?(parts, scope)
          when "\\notin" then !member?(parts, scope)
          when "\\subseteq" then group(parts.fetch(0), scope).within?(group(parts.fetch(1), scope))
          when "\\cup" then group(parts.fetch(0), scope).union(group(parts.fetch(1), scope))
          when "\\cap" then group(parts.fetch(0), scope).intersection(group(parts.fetch(1), scope))
          when "\\" then group(parts.fetch(0), scope).difference(group(parts.fetch(1), scope))
          when "SUBSET" then Values::Group.subsets(group(parts.fetch(0), scope))
          when "Count" then group(parts.fetch(0), scope).size
          when "Int" then Values::Group::INTEGERS
          when "Nat" then Values::Group::NATURALS
          when "STRING" then Values::Group::TEXTS
          else Values.unclear("the operator #{name}")
          end
        end

        def member?(parts, scope)
          one, set = pair(parts, scope)
          Values.group(set).has?(one)
        end
      end
    end
  end
end
