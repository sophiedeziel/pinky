# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # How few texts are enough for each constant of a spec that has half of a flow, where every value is tried with every other. It follows
        # a text through the spec by the names that it gets, whichever module they are in: that finds too many uses, and never too few.
        class Texts
          # What only hands a value on, or can't have a text in it. With any other operator, a text counts as read.
          HANDING_ON = %w[DOMAIN @@ :> \\cup \\cap \\ SUBSET /\\ \\/ ~ => .. + - * \\div % < > <= >= Int Nat STRING TRUE FALSE TLCGet NotFollowed].freeze
          COMPARING = %w[= # /= \\in \\notin \\subseteq].freeze
          NAMING = %i[parameter call constant variable primed].freeze
          private_constant :HANDING_ON, :COMPARING, :NAMING

          # `spec` is the one that is written, with those that it uses, and `modules` are those of the app. `ids` is how many ids there are of a kind.
          def initialize(spec, modules, ids)
            @definitions = spec.modules.values.flat_map(&:definitions)
            @called = @definitions.group_by(&:name)
            @least = [2, ids].max
            @goes = Hash.new { |all, name| all[name] = [] }
            @asked = []
            @lengths = []
            @known = []
            @sure = true
            spec.modules.each_value { |unit| unit.instances.each { |one| one.with.each { |name, value| hand_on(value, name) } } }
            @definitions.each { |one| hand_on(one.body, one.name) && each_part(one.body) { |part| look(part) } }
            read_by_code(modules.flat_map { |mod| Connection.classes(mod) })
          end

          # Whether nothing in the spec or in the code of a guard asks anything of this constant's texts.
          def unread?(name) = @sure && !reached(name).intersect?(@asked | @lengths)

          # The texts to try, of those that there are. What a flow leaves `open` can be empty as well as any other text.
          def few(name, texts, open:)
            sorted = texts.sort_by { |text| [text.length, text] }
            full = sorted.reject(&:empty?)
            full = sorted if open || full.empty?
            return full.first(1) if unread?(name)

            ends = reached(name).intersect?(@lengths) ? [*full.first, *full.last] : Array.new
            different = [*full, *("a".."z")].uniq
            kept = ((texts & @known) | ends)
            (kept | different).first([@least, kept.size].max.to_i)
          end

          private

          def reached(name)
            found = [name]
            found.each { |one| found.concat(@goes.fetch(one, []) - found) }
            found
          end

          def each_part(expression, &)
            yield expression
            expression.parts.each { |part| each_part(part, &) }
            expression.definitions.each { |one| each_part(one.body, &) }
          end

          # The names whose value may be the one of this expression, or in it. `account[id].handle` has only a handle, and DOMAIN only ids.
          def names(expression)
            return [expression.value.to_s] if expression.form == :field
            return [] if expression.value == "DOMAIN" && expression.form == :operator
            return names(expression.parts.fetch(0)) if expression.form == :apply

            own = [(expression.value.to_s.split("!").last.to_s if NAMING.include?(expression.form))].compact
            # What a definition is given goes to its parameters, and what it makes of that has its name.
            return own if expression.form == :call && @called.key?(own.first)

            own | expression.parts.flat_map { |part| names(part) } | expression.definitions.flat_map { |one| names(one.body) }
          end

          def hand_on(expression, to) = names(expression).each { |name| @goes[name] |= [to] }

          def look(part)
            parts = part.parts
            case part.form
            when :exists, :all, :function then hand_on(parts.fetch(0), part.value.to_s)
            when :record then Array(part.value).each_with_index { |field, at| hand_on(parts.fetch(at), field.to_s) }
            when :change then parts.drop(1).each { |path| path.form == :text ? hand_on(parts.fetch(0), path.value.to_s) : @asked |= names(path) }
            when :apply then @asked |= names(parts.fetch(1))
            when :let then part.definitions.each { |one| hand_on(one.body, one.name) }
            when :call then (@called[part.value.to_s.split("!").last.to_s] || []).each { |one| one.parameters.zip(parts).each { |name, given| hand_on(given, name) if given } }
            when :operator then operator(part)
            end
          end

          def operator(part)
            parts = part.parts
            return @lengths |= names(parts.fetch(0)) if part.value == "Len"
            return @asked |= parts.flat_map { |one| names(one) } unless COMPARING.include?(part.value) || HANDING_ON.include?(part.value)
            return unless COMPARING.include?(part.value)
            return hand_on(parts.fetch(1), parts.fetch(0).value.to_s) if part.value == "=" && parts.fetch(0).form == :primed
            return if type?(parts.fetch(1)) || empty?(parts.fetch(1))

            parts.each { |one| each_part(one) { |inner| @known |= [inner.value.to_s] if inner.form == :text } }
            @asked |= parts.flat_map { |one| names(one) }
          end

          # <<>>, which has no text in it: no record is there yet.
          def empty?(value) = value.form == :tuple && value.parts.empty?

          # A set of records, or of every text: each record is in it, whatever its texts are.
          def type?(set)
            set = @called[set.value.to_s.split("!").last.to_s]&.first&.body || set if set.form == :call
            set.form == :record_set || set.value == "STRING"
          end

          # A guard or a rule that isn't written in the spec is a NotFollowed there. A person will write it, so what its code may read counts too.
          # No spec that uses another one checks an …_ensures.
          def read_by_code(classes)
            open = @definitions.reject { |one| one.name.end_with?("_ensures") }.select { |one| to_enum(:each_part, one.body).any? { |part| part.value == "NotFollowed" } }.map(&:name)
            classes.each do |one|
              name = Names.short(one)
              if one < Pinky::Operation then operation(one, open.select { |found| found.match?(/(?:\A|_)#{name}(?:\z|_(?:allowed|any_\w+))/) }, open)
              elsif one < Pinky::Aggregate then rules(one, open.select { |found| found.match?(/(?:\A|_)#{name}_(?:\d+|rules)\z/) }, open)
              end
            end
            @sure = false if open.any?
          end

          # What its decide and its evolve read isn't in one block, so there it is every field.
          def operation(operation, found, open)
            return if found.empty?

            kinds = operation.verb == :creates ? [operation.input] : [operation.aggregate, operation.input]
            operation.guards.each { |guard| note(Block.reads(guard.condition, kinds)) }
            note(kinds.map { |kind| kind.fields.map(&:name) }) if found.any? { |name| name.include?("_any_") }
            found.each { |name| open.delete(name) }
          end

          def rules(aggregate, found, open)
            return if found.empty?

            aggregate.invariants.each { |rule| note(Block.reads(rule.condition, [aggregate])) }
            found.each { |name| open.delete(name) }
          end

          def note(fields)
            fields ? @asked |= fields.flatten.map(&:to_s) : @sure = false
          end
        end
      end
    end
  end
end
