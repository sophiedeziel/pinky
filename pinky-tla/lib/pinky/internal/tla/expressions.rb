# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # Turns SANY's expressions into Spec::Expression. It names every form that it reads, and any other raises Unread: a
      # form is never skipped (RFC 0016, "The part of TLA+ that Pinky reads").
      class Expressions
        # A form that Pinky doesn't read, and the line where it is.
        class Unread < StandardError
          attr_reader :line

          def initialize(what, line)
            super(what)
            @line = line
          end
        end

        # TLA+'s own operators, by SANY's names for them.
        BUILT_IN = {
          "=" => "=", "/=" => "/=", "\\land" => "/\\", "$ConjList" => "/\\", "\\lor" => "\\/", "$DisjList" => "\\/", "\\lnot" => "~", "=>" => "=>",
          "\\in" => "\\in", "\\notin" => "\\notin", "\\" => "\\", "\\union" => "\\cup", "\\intersect" => "\\cap", "\\subseteq" => "\\subseteq",
          "SUBSET" => "SUBSET", "DOMAIN" => "DOMAIN", "STRING" => "STRING", "TRUE" => "TRUE", "FALSE" => "FALSE"
        }.freeze
        # Those of the modules that come with TLA+.
        STANDARD = {
          "+" => "+", "-" => "-", "-." => "-", "*" => "*", "\\div" => "\\div", "%" => "%", "<" => "<", ">" => ">", "\\leq" => "<=", "\\geq" => ">=",
          ".." => "..", "Int" => "Int", "Nat" => "Nat", "Len" => "Len", "@@" => "@@", ":>" => ":>"
        }.freeze
        # Those of the module that comes with Pinky.
        PINKYS = %w[Blank Sum Count NotCompared NotFollowed].freeze
        INSTEAD = { "Cardinality" => "Cardinality: write Count, which comes with Pinky" }.freeze
        # What a person writes for a form that SANY names in its own way.
        WRITTEN = {
          "$BoundedChoose" => "CHOOSE", "$UnboundedChoose" => "CHOOSE", "$UnboundedForall" => "\\A without a set", "$UnboundedExists" => "\\E without a set",
          "$SubsetOf" => "a set with a condition, {x \\in S : …}", "$SetOfAll" => "a set made from another, {… : x \\in S}", "$CartesianProd" => "\\X",
          "$SquareAct" => "[A]_v without [] before it", "$AngleAct" => "<<A>>_v", "$TemporalForall" => "\\AA", "$TemporalExists" => "\\EE",
          "$NonRecursiveFcnSpec" => "a definition f[x \\in S] == …", "$RecursiveFcnSpec" => "a definition f[x \\in S] == …",
          "$Nop" => "a name for a part of a definition, such as A!1", "\\equiv" => "<=>"
        }.freeze
        NAME = /\A\w+\z/
        private_constant :BUILT_IN, :STANDARD, :PINKYS, :INSTEAD, :WRITTEN, :NAME

        # `entries` is SANY's table: what each UID stands for.
        def initialize(entries)
          @entries = entries
        end

        def entry(reference) = @entries.fetch(reference.uid) { raise XML::Unexpected, "no entry for a #{reference.name}" }

        # The name of the module where `definition` is written, also when another module took it through INSTANCE.
        def home(definition) = entry(entry(definition.child("originalOperator").only).child("originallyDefinedInModule").only).called

        def definition(node)
          name = node.called
          line = node.line
          unread("RECURSIVE", node) if node.child?("recursive")
          unread("LOCAL", node) if node.child?("local")
          unread("a definition of the operator #{name}", node) unless name.match?(NAME)

          parameters = node.child("params").children.map { |parameter| parameter(entry(parameter.child("FormalParamNodeRef")), node) }
          comment = node.child?("pre-comments") ? node.child("pre-comments").text.gsub(/\(\*+|\*+\)/, "").lines.map(&:strip).join("\n").strip : ""
          Spec::Definition.new(name:, parameters:, body: read(node.child("body").only), comment:, line:)
        end

        def read(node)
          case node.name
          when "NumeralNode" then made(node, :number, Integer(node.child("IntValue").text, 10))
          when "StringNode" then made(node, :text, node.child("StringValue").text)
          when "AtNode" then made(node, :at)
          when "LabelNode" then label(node)
          when "LetInNode" then let(node)
          when "OpApplNode" then applied(node, entry(node.child("operator").only))
          when "DecimalNode" then unread("a number that isn't whole", node)
          when "OpArgNode" then unread("an operator given to another one, or LAMBDA", node)
          else unread(node.name, node)
          end
        end

        def unread(what, node) = raise(Unread.new(what, node.line))

        private

        def made(node, form, value = nil, parts = [], definitions: []) = Spec::Expression.new(form:, value:, parts:, definitions:, line: node.line, place: node.place)

        def label(node)
          unread("a label with parameters", node) unless node.child("params").children.empty?
          made(node, :label, node.called, [read(node.child("body").only)])
        end

        def let(node)
          inside = node.child("opDefs").children
          unread("INSTANCE inside a LET", node) unless inside.all? { |reference| reference.name == "UserDefinedOpKindRef" }
          made(node, :let, nil, [read(node.child("body").only)], definitions: inside.map { |reference| definition(entry(reference)) })
        end

        def operands(node) = node.child("operands").children

        def applied(node, operator)
          name = operator.called
          case operator.name
          when "FormalParamNode" then operands(node).empty? ? made(node, :parameter, name) : unread("an operator given to another one", node)
          when "OpDeclNode" then declared(node, operator)
          when "UserDefinedOpKind" then defined(node, operator)
          when "BuiltInKind" then built_in(node, name)
          else unread(name, node)
          end
        end

        def declared(node, operator)
          unread("a constant with parameters", node) unless operands(node).empty?
          made(node, Expressions.variable?(operator) ? :variable : :constant, operator.called)
        end

        # The numbers are SANY's kinds of declaration.
        def self.variable?(declaration)
          case declaration.child("kind").text
          when "2" then false
          when "3" then true
          else raise XML::Unexpected, "a declaration of kind #{declaration.child("kind").text}"
          end
        end

        # By the module that defines it, and not only by its name: a spec could define a + of its own.
        def defined(node, operator)
          home = home(operator)
          own = entry(operator.child("originalOperator").only).called
          return made(node, :call, operator.called, all(node)) unless Tools::STANDARD.include?(home) || home == Tools::PINKYS
          return made(node, :operator, own, all(node)) if home == Tools::PINKYS && PINKYS.include?(own)
          return level(node) if own == "TLCGet"

          known = STANDARD[own] if home != Tools::PINKYS
          made(node, :operator, known || unread(INSTEAD.fetch(own, own), node), all(node))
        end

        # The bound on steps, TLCGet("level") <= 5. Anything else that TLC counts would depend on how it runs.
        def level(node)
          asked = all(node)
          unread("TLCGet of anything but \"level\"", node) unless asked.map { |part| [part.form, part.value] } == [[:text, "level"]]
          made(node, :operator, "TLCGet", asked)
        end

        def all(node) = operands(node).map { |operand| read(operand) }

        def built_in(node, name)
          operator = BUILT_IN[name]
          return made(node, :operator, operator, all(node)) if operator

          case name
          when "'" then primed(node)
          when "UNCHANGED" then unchanged(node)
          when "$BoundedForall" then bound(node, :all)
          when "$BoundedExists" then bound(node, :exists)
          when "$FcnConstructor" then function(node)
          when "$IfThenElse" then made(node, :if, nil, all(node))
          when "$Case" then arms(node)
          when "$SetEnumerate" then made(node, :set, nil, all(node))
          when "$Tuple" then tuple(node)
          when "$RcdConstructor" then fields(node, :record)
          when "$SetOfRcds" then fields(node, :record_set)
          when "$RcdSelect" then field(node)
          when "$FcnApply" then made(node, :apply, nil, all(node))
          when "$SetOfFcns" then made(node, :functions, nil, all(node))
          when "$Except" then except(node)
          when "[]" then always(node)
          when "<>" then eventually(node)
          when "~>" then made(node, :leads_to, nil, all(node))
          when "$WF" then made(node, :weak_fairness, nil, all(node))
          when "$SF" then made(node, :strong_fairness, nil, all(node))
          else unread(WRITTEN.fetch(name, name.delete_prefix("$")), node)
          end
        end

        def primed(node)
          of = read(node.child("operands").only)
          of.form == :variable ? made(node, :primed, of.value) : unread("' after anything but a variable", node)
        end

        def unchanged(node)
          of = read(node.child("operands").only)
          named = %i[variable tuple].include?(of.form) || (of.form == :call && of.parts.empty?)
          named ? made(node, :unchanged, nil, [of]) : unread("UNCHANGED of anything but variables", node)
        end

        # Each name that it binds, with its set, in order.
        def bounds(node)
          found = node.child("boundSymbols").children
          raise XML::Unexpected, "nothing is bound" if found.empty?

          found.flat_map do |bound|
            unread("a name without a set", node) unless bound.name == "bound"
            unread("<<a, b>> \\in S, which binds two names at once", node) if bound.child?("tuple")
            *names, set = bound.children
            raise XML::Unexpected, "nothing is bound" unless set && names.any?

            names.map { |name| [parameter(entry(name), node), read(set)] }
          end
        end

        # No set can use a name that is bound beside it, so one inside the other says the same.
        def bound(node, form)
          bounds(node).reverse.reduce(read(node.child("operands").only)) { |body, (name, set)| made(node, form, name, [set, body]) }
        end

        def function(node)
          found = bounds(node)
          unread("a function of more than one value", node) if found.size > 1
          name, set = found.fetch(0)
          made(node, :function, name, [set, read(node.child("operands").only)])
        end

        # The two sides of each of SANY's pairs.
        def pairs(nodes)
          nodes.map do |pair|
            left, right = operands(pair)
            raise XML::Unexpected, "half a pair" unless left && right

            [left, right]
          end
        end

        # SANY writes OTHER as the text "$Other", and only that one is nowhere in the file.
        def arms(node)
          parts = pairs(operands(node)).flat_map { |condition, value| condition.child?("location") ? [read(condition), read(value)] : [read(value)] }
          made(node, :case, nil, parts)
        end

        # <<>> is the empty function. With anything in it, it has to be the list of variables that a step or UNCHANGED takes.
        def tuple(node)
          inside = all(node)
          unread("a tuple of anything but variables", node) unless inside.all? { |part| part.form == :variable }
          made(node, :tuple, nil, inside)
        end

        def fields(node, form)
          found = pairs(operands(node))
          made(node, form, found.map { |name, _| name.child("StringValue").text }, found.map { |_, value| read(value) })
        end

        def field(node)
          record, name = operands(node)
          raise XML::Unexpected, "a field without a name" unless record && name

          made(node, :field, name.child("StringValue").text, [read(record)])
        end

        def except(node)
          changed, *changes = operands(node)
          raise XML::Unexpected, "EXCEPT without a function" unless changed

          parts = changes.flat_map { |change| pairs([change]).map { |path, value| made(change, :change, nil, [read(value), *all(path)]) } }
          made(node, :except, nil, [read(changed), *parts])
        end

        # [] says [][A]_v here, or []<>P: P again and again (RFC 0030).
        def always(node)
          step = node.child("operands").only
          return made(node, :always, nil, all(step)) if operator?(step, "$SquareAct")
          return made(node, :infinitely_often, nil, all(step)) if operator?(step, "<>")

          unread("[] before anything but [A]_v or <>", node)
        end

        # <>P, or <>[]P: from some point on, always P (RFC 0030).
        def eventually(node)
          inner = node.child("operands").only
          return made(node, :eventually, nil, all(node)) unless operator?(inner, "[]") && !operator?(inner.child("operands").only, "$SquareAct")

          made(node, :eventually_always, nil, all(inner))
        end

        def operator?(node, name) = node.name == "OpApplNode" && entry(node.child("operator").only).called == name

        def parameter(node, place) = node.child("arity").text == "0" ? node.called : unread("a parameter that is an operator, such as Op(_)", place)
      end
    end
  end
end
