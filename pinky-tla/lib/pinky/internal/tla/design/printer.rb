# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Design
        # Writes an expression that Pinky read back as TLA+, for the checks that pnk spec adds to a spec (Checks). Every operator gets
        # parentheses, so nothing depends on how TLA+ binds them. A label is left out: it changes nothing of what the condition says.
        #
        # An expression of another module is written as the spec sees it: through `Passes == INSTANCE Passes WITH pass <- passes_pass`,
        # a call of UseRides_after is Passes!UseRides_after, and the variable pass is passes_pass.
        class Printer
          # Where an expression is written. `prefix` comes before each definition of its module, such as "Passes!", and `with` has what each
          # constant and variable of that module stands for, written where `outer` says. The spec's own module has neither.
          Scope = Data.define(:prefix, :with, :outer)
          ROOT = Scope.new(prefix: "", with: nil, outer: nil)

          INFIX = ["+", "*", "\\div", "%", "=", "/=", "<", ">", "<=", ">=", "..", "\\in", "\\notin", "\\", "\\cup", "\\cap", "\\subseteq", "@@", ":>", "=>"].freeze
          NAMED = %w[Int Nat STRING TRUE FALSE].freeze
          APPLIED = %w[Len Blank Sum Count NotCompared NotFollowed TLCGet].freeze
          ESCAPED = { "\\" => "\\\\", "\"" => "\\\"", "\t" => "\\t", "\n" => "\\n", "\r" => "\\r", "\f" => "\\f" }.freeze
          private_constant :INFIX, :NAMED, :APPLIED, :ESCAPED

          # A form that can't be written back. Pinky never leaves it out: the check isn't made.
          class Unwritten < StandardError; end

          # `taken` are the names that the module with the checks has already. A parameter, a LET or a bound name with one of them is renamed.
          def initialize(taken)
            @taken = taken.to_set
          end

          # The text of `expression`. `locals` has the name that each parameter, bound name and LET has in the text.
          def write(expression, scope = ROOT, locals = {})
            parts = expression.parts
            case expression.form
            when :number then expression.value.to_s
            when :text then text(expression.value.to_s)
            when :constant, :variable then declared(expression.value.to_s, scope)
            when :parameter then locals.fetch(expression.value.to_s) { expression.value.to_s }
            when :primed then "(#{declared(expression.value.to_s, scope)})'"
            when :call then call(expression, scope, locals)
            when :operator then operator(expression, scope, locals)
            when :label then write(one(parts), scope, locals)
            when :all, :exists then bound(expression, scope, locals)
            when :function
              name, inner = bind(expression.value.to_s, locals)
              "[#{name} \\in #{write(parts.fetch(0), scope, locals)} |-> #{write(parts.fetch(1), scope, inner)}]"
            when :if then if_text(parts, scope, locals)
            when :case then case_text(parts, scope, locals)
            when :let then let(expression, scope, locals)
            when :set then "{#{all(parts, scope, locals).join(", ")}}"
            when :tuple then "<<#{all(parts, scope, locals).join(", ")}>>"
            when :record then fields(expression, scope, locals, " |-> ")
            when :record_set then fields(expression, scope, locals, " : ")
            when :field then "(#{write(one(parts), scope, locals)}).#{expression.value}"
            when :apply then "(#{write(parts.fetch(0), scope, locals)})[#{all(parts.drop(1), scope, locals).join(", ")}]"
            when :functions then "[#{write(parts.fetch(0), scope, locals)} -> #{write(parts.fetch(1), scope, locals)}]"
            when :except then except(parts, scope, locals)
            when :at then "@"
            when :unchanged then "UNCHANGED #{write(one(parts), scope, locals)}"
            when :eventually then "<>(#{write(one(parts), scope, locals)})"
            else raise Unwritten, "#{expression.form} at line #{expression.line}"
            end
          end

          # The name that a local gets in the text, and the locals with it.
          def bind(name, locals)
            given = name
            given = "#{name}_#{(1..).find { |n| !@taken.include?("#{name}_#{n}") && !locals.value?("#{name}_#{n}") }}" if @taken.include?(name)
            [given, locals.merge(name => given)]
          end

          # What a constant or a variable of the module of `scope` is, as the spec sees it.
          def declared(name, scope)
            with = scope.with
            return name unless with

            given = with[name] or raise Unwritten, "#{name} has no value in the INSTANCE"
            write(given, scope.outer || ROOT)
          end

          private

          def one(parts) = parts.fetch(0)
          def all(parts, scope, locals) = parts.map { |part| write(part, scope, locals) }

          def text(value)
            raise Unwritten, "a text with a character that TLA+ can't write" if value.match?(/[\u0000-\u0008\u000B\u000E-\u001F]/)

            "\"#{value.gsub(/[\\"\t\n\r\f]/, ESCAPED)}\""
          end

          def call(expression, scope, locals)
            name = expression.value.to_s
            called = locals.fetch(name) { "#{scope.prefix}#{name}" }
            expression.parts.empty? ? called : "#{called}(#{all(expression.parts, scope, locals).join(", ")})"
          end

          def operator(expression, scope, locals)
            name = expression.value.to_s
            parts = all(expression.parts, scope, locals)
            if ["/\\", "\\/"].include?(name) then "(#{parts.map { |part| "(#{part})" }.join(" #{name} ")})"
            elsif name == "~" then "~(#{parts.fetch(0)})"
            elsif name == "-" then parts.one? ? "(-(#{parts.fetch(0)}))" : "((#{parts.fetch(0)}) - (#{parts.fetch(1)}))"
            elsif %w[SUBSET DOMAIN].include?(name) then "(#{name} (#{parts.fetch(0)}))"
            elsif NAMED.include?(name) then name
            elsif APPLIED.include?(name) then "#{name}(#{parts.join(", ")})"
            elsif INFIX.include?(name) && parts.size == 2 then "((#{parts.fetch(0)}) #{name} (#{parts.fetch(1)}))"
            else raise Unwritten, "the operator #{name} with #{parts.size} operands"
            end
          end

          def bound(expression, scope, locals)
            name, inner = bind(expression.value.to_s, locals)
            "(#{expression.form == :all ? "\\A" : "\\E"} #{name} \\in #{write(expression.parts.fetch(0), scope, locals)} : #{write(expression.parts.fetch(1), scope, inner)})"
          end

          def if_text(parts, scope, locals)
            condition, yes, no = all(parts, scope, locals)
            "(IF #{condition} THEN #{yes} ELSE #{no})"
          end

          def case_text(parts, scope, locals)
            written = all(parts, scope, locals)
            arms = written.each_slice(2).map { |arm| arm.size == 2 ? "#{arm.fetch(0)} -> #{arm.fetch(1)}" : "OTHER -> #{arm.fetch(0)}" }
            "(CASE #{arms.join(" [] ")})"
          end

          # Each definition of a LET sees those before it.
          def let(expression, scope, locals)
            inner = locals
            written = expression.definitions.map do |definition|
              name, inner = bind(definition.name, inner)
              parameters = inner
              names = definition.parameters.map { |parameter| bind(parameter, parameters).tap { |_, with| parameters = with }.first }
              "#{name}#{"(#{names.join(", ")})" unless names.empty?} == #{write(definition.body, scope, parameters)}"
            end
            "(LET #{written.join("\n    ")}\n IN #{write(expression.parts.fetch(0), scope, inner)})"
          end

          def fields(expression, scope, locals, between)
            names = Array(expression.value)
            "[#{names.zip(all(expression.parts, scope, locals)).map { |name, value| "#{name}#{between}#{value}" }.join(", ")}]"
          end

          # A field in a path is a text: !["aboard"] says the same as !.aboard.
          def except(parts, scope, locals)
            written = parts.drop(1).map do |change|
              "!#{change.parts.drop(1).map { |step| "[#{write(step, scope, locals)}]" }.join} = #{write(change.parts.fetch(0), scope, locals)}"
            end
            "[#{write(parts.fetch(0), scope, locals)} EXCEPT #{written.join(", ")}]"
          end
        end
      end
    end
  end
end
