# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Contents
        # The definitions of a spec that stands alone, what is written in each, and which others it calls.
        class Text
          # What is true or false whatever is in it.
          TRUTHS = %w[= /= < > <= >= /\\ \\/ ~ => \\in \\notin \\subseteq TRUE FALSE Blank].freeze
          TRUE_FORMS = %i[label all exists unchanged always eventually infinitely_often eventually_always leads_to weak_fairness strong_fairness].freeze
          VALUES = %i[number text set tuple record record_set function functions except].freeze
          MARKS = %w[NotCompared NotFollowed].freeze
          EFFECTS = %i[primed unchanged].freeze
          # What says something of every step, and so can name an action without being one.
          OF_STEPS = %i[always weak_fairness strong_fairness].freeze
          private_constant :TRUTHS, :TRUE_FORMS, :VALUES, :EFFECTS, :OF_STEPS

          # What one definition has in it: every expression, and the definitions that it calls. The direct ones
          # aren't in what says something of every step, such as [][…]_v.
          # `foreign` are the calls that go through an INSTANCE.
          Read = Data.define(:nodes, :calls, :direct_nodes, :direct_calls, :foreign)
          private_constant :Read

          def initialize(spec)
            @spec = spec
            @units = Hash.new.compare_by_identity
            modules = [spec.root]
            modules.each { |unit| modules.concat(beside(unit) - modules) }
            modules.each { |unit| unit.definitions.each { |one| @units[one] = unit } }
            @modules = modules
            @read = Hash.new.compare_by_identity
          end

          # The module of the spec, what it EXTENDS and its requirements.
          attr_reader :modules

          def definitions = @units.keys
          def unit(definition) = @units.fetch(definition)

          # Whether this module is the spec's own or one that it EXTENDS, and not the requirements or what only they use.
          # EXTENDS can bring in the requirements too: `except` leaves out that module, and what only it brings in.
          def own?(unit, except: nil) = shared(@spec.root, except:).any? { |one| one.equal?(unit) }

          # The first definition that an expression of this module gets to through an INSTANCE, directly or not, or nil. There, names, constants
          # and variables can stand for something else. How it is named decides, and not its module: the spec can EXTENDS that one too.
          def foreign(expression, unit)
            read = look(expression, unit, [])
            read.foreign.first || reach(read.calls).lazy.flat_map { |one| read(one).foreign }.first
          end

          # Whether this name of a module is its own or that of one that it EXTENDS, and not one of an INSTANCE, with a name or without.
          def shares?(unit, name) = shared(unit).any? { |other| other.definitions.any? { |one| one.name == name } }

          # The definition that `name` means in a module, or nil. A module doesn't see those of one that extends it.
          def find(unit, name)
            first, rest = name.split("!", 2)
            instance = unit.instances.find { |one| one.name == first } if rest
            return find(@spec.modules.fetch(instance.of), rest.to_s) if instance

            unit.definitions.find { |one| one.name == name } || seen_from(unit).lazy.filter_map { |other| find(other, name) }.first
          end

          # These definitions and all that they call, directly or not. With `direct`, not through [][…]_v or fairness.
          def reach(from, direct: false)
            # escape: an empty hash doesn't say what it will hold.
            found = Hash.new.compare_by_identity #: Hash[Spec::Definition, bool]
            left = from.dup
            while (one = left.pop)
              next if found.key?(one)

              found[one] = true
              left.concat(direct ? read(one).direct_calls : read(one).calls)
            end
            found.keys
          end

          def nodes(definition) = read(definition).nodes
          def calls(definition) = read(definition).calls

          # What this definition calls in what it says of every step.
          def called_in_steps(definition)
            read = read(definition)
            read.calls.reject { |one| read.direct_calls.any? { |other| other.equal?(one) } }
          end

          # The definitions that an expression of this module calls.
          def called(expression, unit) = look(expression, unit, []).calls

          # Whether it says what happens to a variable, as an action does.
          def effect?(definition)
            reach([definition], direct: true).any? { |one| read(one).direct_nodes.any? { |node| EFFECTS.include?(node.form) } }
          end

          # Whether it gives a variable its next value, as in x' = …, x' \in … or UNCHANGED x, and doesn't only compare the two states.
          def changes?(definition)
            reach([definition], direct: true).any? do |one|
              read(one).direct_nodes.any? { |node| node.form == :unchanged || (node.form == :operator && ["=", "\\in"].include?(node.value) && node.parts.any? { |part| part.form == :primed }) }
            end
          end

          # Whether what it says is true or false: true, false for any other value, or nil when Pinky can't tell.
          def truth?(definition) = truth(definition.body, unit(definition), Hash.new)

          def marks(definition) = marks_in(definition.body, unit(definition))

          # The marks of an expression of this module, and of all that it calls.
          def marks_in(expression, unit)
            read = look(expression, unit, [])
            (marked(read.nodes, unit) + reach(read.calls).flat_map { |one| marked(nodes(one), unit(one)) }).uniq
          end

          private

          def marked(nodes, unit)
            nodes.select { |node| node.form == :operator && MARKS.include?(node.value) }.map do |node|
              said = node.parts.first
              Mark.new(word: node.value.to_s, said: (said.value.to_s if said&.form == :text), unit: unit.name, line: node.line)
            end
          end

          def beside(unit) = [*unit.extends, *unit.instances.map(&:of)].filter_map { |name| @spec.modules[name] }
          def seen_from(unit) = [*unit.extends, *unit.instances.reject(&:name).map(&:of)].filter_map { |name| @spec.modules[name] }

          def read(definition) = @read[definition] ||= look(definition.body, unit(definition), [])

          # `locals` are the names of the LETs around it. They come first: a module that extends this one can have the same.
          def look(expression, unit, locals)
            return of_steps(expression, unit, locals) if OF_STEPS.include?(expression.form)

            locals += expression.definitions.map(&:name)
            inside = [*expression.parts, *expression.definitions.map(&:body)].map { |part| look(part, unit, locals) }
            own = own_call(expression, unit, locals)
            foreign = own.reject { shares?(unit, expression.value.to_s) }
            Read.new(nodes: [expression, *inside.flat_map(&:nodes)], calls: [*own, *inside.flat_map(&:calls)],
                     direct_nodes: [expression, *inside.flat_map(&:direct_nodes)], direct_calls: [*own, *inside.flat_map(&:direct_calls)],
                     foreign: foreign + inside.flat_map(&:foreign))
          end

          def of_steps(expression, unit, locals)
            inside = expression.parts.map { |part| look(part, unit, locals) }
            Read.new(nodes: [expression, *inside.flat_map(&:nodes)], calls: inside.flat_map(&:calls), direct_nodes: [expression], direct_calls: [],
                     foreign: inside.flat_map(&:foreign))
          end

          def own_call(expression, unit, locals)
            name = expression.value.to_s
            return [] if expression.form != :call || locals.include?(name)

            [find(unit, name) || raise(ArgumentError, "no definition of #{name} in #{unit.name}")]
          end

          def truth(expression, unit, locals)
            return true if TRUE_FORMS.include?(expression.form)
            return false if VALUES.include?(expression.form)

            parts = expression.parts
            case expression.form
            when :operator then MARKS.include?(expression.value) ? truth(parts.fetch(1), unit, locals) : TRUTHS.include?(expression.value)
            when :constant then false if set?(expression.value.to_s, unit)
            when :if then either(parts.drop(1), unit, locals)
            when :case then either(parts.each_slice(2).map { |arm| arm.fetch(-1) }, unit, locals)
            when :let then truth(parts.fetch(0), unit, locals.merge(expression.definitions.to_h { |one| [one.name, one] }))
            when :call
              local = locals[expression.value.to_s]
              return truth(local.body, unit, locals) if local

              # A parameter says what it is given, as in Wrap(F) == F.
              own_call(expression, unit, []).fetch(0).then do |one|
                given = one.body.form == :parameter && parts[one.parameters.index(one.body.value.to_s) || parts.size]
                given ? truth(given, unit, locals) : truth?(one)
              end
            end
          end

          # Whether this constant is known to be a set, or another value that isn't TRUE or FALSE. In the spec's own modules, an ASSUME says it, as
          # in Issue_rides \subseteq Int. In another one, only what WITH gives says it: TLC doesn't check the ASSUMEs there. A module that is
          # used in both ways needs both.
          def set?(constant, unit)
            here = shared(@spec.root)
            return false if here.include?(unit) && here.flat_map(&:assumptions).none? { |one| says_set?(one.body, constant) }

            modules.all? do |user|
              given = user.instances.select { |one| shared(@spec.modules.fetch(one.of)).include?(unit) }
              given.all? { |one| truth(one.with.fetch(constant), user, Hash.new) == false }
            end
          end

          # A module and those that it EXTENDS, directly or not: they share their constants.
          def shared(unit, except: nil) = [unit, *(unit.extends - [except]).filter_map { |name| @spec.modules[name] }.flat_map { |other| shared(other, except:) }]

          def says_set?(body, constant)
            set = body.parts.first
            body.form == :operator && body.value == "\\subseteq" && set&.form == :constant && set.value == constant
          end

          # One side that is true or false says it of the other one too.
          def either(sides, unit, locals)
            found = sides.map { |side| truth(side, unit, locals) }
            return true if found.include?(true)

            found.include?(nil) ? nil : false
          end
        end
      end
    end
  end
end
