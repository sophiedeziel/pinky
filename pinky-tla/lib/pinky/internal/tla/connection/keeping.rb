# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Connection
        # What another spec asks of a part that wasn't followed, such as UseRide_keeps(before, after, pass_id). As a condition of a flow it
        # takes away the calls that don't keep it. So it may only limit what the part leaves open, and only by the rules of its module:
        # anything else would hide what the part does wrong, where it has to show.
        class Keeping
          # What says the opposite of each comparison.
          OPPOSITE = { "<=" => ">", ">" => "<=", "<" => ">=", ">=" => "<", "=" => "#", "#" => "=", "/=" => "=", "\\in" => "\\notin", "\\notin" => "\\in" }.freeze
          private_constant :OPPOSITE

          # `listed` are the rules that its .cfg lists, or nil when that isn't known. Nobody checks any other.
          def initialize(whole, listed)
            @whole = whole
            @listed = listed
          end

          # What is wrong with the _keeps of a part, as [line, problem], or nil. `place` is its module, and `variable` what it is about there.
          def problem(part, variable, place)
            keeps, = @whole.definition("#{part}_keeps", place)
            after, = @whole.definition("#{part}_after", place)
            return unless keeps && after

            line = keeps.line
            before, made, id, *given = keeps.parameters
            open = after.parameters.drop(keeps.parameters.size - 1)
            return [line, "#{keeps.name} is there, and #{after.name} leaves nothing open any more. It would hide what #{after.name} does wrong: delete it"] if open.empty? || id.nil?

            names = [before, id, *given].each_with_index.to_h { |name, at| [name.to_s, @whole.number(:taken, at)] }
            @id = names.fetch(id)
            @record = @whole.number(:apply, nil, [@whole.of(variable, place), @id])
            opened = open.to_h { |name| [name, @whole.number(:taken, name)] }
            taken = after.parameters.zip([*names.values, *opened.values]).to_h
            written = fields(@whole.of(after.body, place.with(names: taken))) or return [after.line, "Pinky can't tell what #{after.name} leaves open, so it can't use #{keeps.name}: delete that one"]
            @fields = written
            @open = opened.values
            @rules = rules(variable, place)
            asked = conditions(@whole.of(keeps.body, place.with(names: { **names, made.to_s => @whole.of(variable, place) })))
            wrong = asked.lazy.filter_map { |one| why(one) }.first
            [line, "#{keeps.name} #{wrong}. It could hide what #{after.name} does wrong: delete it"] if wrong
          end

          private

          def why(asked)
            return if unwritten?(asked)

            rule, sure = asked, nil
            if !@rules.include?(asked) && @whole.operator?(asked, "\\/")
              sure, *rest = @whole.node(asked).parts
              rule = rest.size == 1 ? rest.fetch(0) : @whole.number(:operator, "\\/", rest)
            end
            return "asks for something that isn't a rule of its module#{" in the .cfg" if @listed}" unless @rules.include?(rule)

            return if settled?(rule)

            reads = read(rule) or return "asks for more than the fields of the record"
            closed = reads.reject { |field| open?(field, sure) || (@changes && !@fields.key?(field)) }
            "limits #{closed.join(" and ")}, which its part doesn't leave open" if closed.any?
          end

          # Whether a rule such as kind # "inbox" \/ … always holds, by a text that the part writes there. Then it takes no call away.
          def settled?(rule)
            return false unless @whole.operator?(rule, "\\/")

            @whole.node(rule).parts.map { |part| @whole.node(part) }.any? do |one|
              field, text = one.parts.map { |part| @whole.node(part) }
              next false unless one.form == :operator && %w[= # /=].include?(one.value) && field && text && field.form == :field && field.parts == [@record] && text.form == :text

              made = @fields[field.value.to_s]&.then { |number| @whole.node(number) }
              made && made.form == :text ? (made.value == text.value) == (one.value == "=") : false
            end
          end

          # Whether the part leaves this field open: always, or in every case but the one in which `sure` holds.
          def open?(field, sure)
            made = @fields[field] or return false
            return @open.include?(made) if sure.nil?

            node = @whole.node(made)
            return false unless node.form == :if

            condition = node.parts.fetch(0)
            (@open.include?(node.parts.fetch(1)) && sure == opposite(condition)) || (@open.include?(node.parts.fetch(2)) && sure == condition)
          end

          def opposite(number)
            node = @whole.node(number)
            return node.parts.fetch(0) if node.value == "~"

            other = OPPOSITE[node.value.to_s] if node.form == :operator
            @whole.number(:operator, other || "~", other ? node.parts : [number])
          end

          # NotFollowed("where", TRUE) asks for nothing.
          def unwritten?(number) = @whole.operator?(number, "NotFollowed") && @whole.operator?(@whole.node(number).parts.fetch(1), "TRUE")

          # The fields that a rule reads of the record, or nil when it takes the record in another way.
          def read(rule)
            about = @whole.all(rule).select { |node| node.parts.include?(@record) }
            about.map { |node| node.value.to_s }.uniq if about.all? { |node| node.form == :field }
          end

          # What the part writes in each field: of a new record, or of one that it changes.
          def fields(made)
            node = @whole.node(made)
            @changes = node.form == :except
            if @changes
              changes = node.parts.drop(1).map { |one| @whole.node(one).parts }
              return unless changes.all? { |_, *path| path.size == 2 && path.fetch(0) == @id && @whole.node(path.fetch(1)).form == :text }

              return changes.to_h { |parts| [@whole.node(parts.fetch(2)).value.to_s, parts.fetch(0)] }
            end
            return unless @whole.operator?(made, "@@") && @whole.operator?(node.parts.fetch(1), ":>")

            id, record = @whole.node(node.parts.fetch(1)).parts.then { |one, all| [one, @whole.node(all || made)] }
            names = record.value
            names.each_with_index.to_h { |name, at| [name.to_s, record.parts.fetch(at)] } if id == @id && record.form == :record && names.is_a?(Array)
          end

          # What each rule of the module says of one record, such as Pass_1 == \A pass_id \in DOMAIN pass : …
          def rules(variable, place)
            place.unit.definitions.select { |one| @listed&.include?(one.name) != false }.map(&:body).select { |body| body.form == :all && about?(body.parts.fetch(0), variable) }
                 .flat_map { |body| conditions(@whole.of(body.parts.fetch(1), place.with(names: { body.value.to_s => @id }))).then { |all| all | [one_of(all)] } }
          end

          def about?(set, variable) = set.value == "DOMAIN" && set.parts.fetch(0).form == :variable && set.parts.fetch(0).value == variable.value
          def one_of(all) = all.size == 1 ? all.fetch(0) : @whole.number(:operator, "/\\", all)
          def conditions(number) = @whole.operator?(number, "/\\") ? @whole.node(number).parts : [number]
        end
      end
    end
  end
end
