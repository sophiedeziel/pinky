# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # The values that TLC tries, as the .cfg and what of them only the .tla can hold.
        class Config
          # The most calls of one action, or changes by the environment, from one state. On one app's spec, 4,096 took TLC 17
          # seconds, and 472,392 didn't finish (RFC 0016, "The values to try").
          MOST = 4_096
          # The most changes of the environment from one state. Each leads to another state, where a refused call leads to none.
          MOST_CHANGES = 100
          # What a .cfg can write of a text.
          PLAIN = /\A[\w ]*\z/
          private_constant :PLAIN

          # `branches` are what can be called, and `any` how many values each field has of the records that
          # the environment makes, by their kind.
          def initialize(scope, records, branches, any, bounds, texts = nil)
            @texts = texts
            @scope = scope
            @records = records
            @branches = branches
            @any = any
            @bounds = bounds
            @fewer = []
            # At most two ids of each kind. A kind that `trim` gives fewer ids loses the others from the values after it.
            chooser = Values.new(scope.numbers, scope.kinds.values.map { |kind| [kind.aggregate, (1..[bounds.per_kind, 2].min).map { |number| Config.id(kind, number) }] })
            @values = scope.constants.to_h { |constant| [constant.name, chooser.of(constant)] }
            borrowed = scope.used.each_value.flat_map(&:borrowed)
            borrowed.each { |one| @values[one.name] = declared((one.values + own(one, chooser)).uniq(&:value)) }
            @elsewhere = borrowed.to_h { |one| [one.name, one.left(@values.fetch(one.name)) + (one.values - @values.fetch(one.name)).select { |value| one.type == "AnyId" && value }.flat_map(&:missed)] }
            @chooser = chooser
            @left_out = []
            @tried = {}
            @few = {}
            take_few_texts(borrowed) if scope.used.any? && scope.slice.flows.any? { |flow| flow.callable && !scope.slice.whole?(flow) }
            trim
            fewer(borrowed) if @fewer.any?
          end

          # Definitions for the values that a .cfg can't hold: a number below 0, and a text with other characters.
          def definitions
            @values.reject { |_, values| values.all? { |one| plain?(one.value) } }.map { |name, values| "#{tried(name)} == {#{written(values)}}" } +
              @scope.numbers.replaced.select { |_, number| number.negative? }.map { |name, number| "#{tried(name)} == #{number}" }
          end

          def text(invariants)
            changes = ", and #{Search::Result.grouped(self.changes)} changes by other modules" if @any.any?
            lines = [
              "The values that TLC tries. They say how much is tried, and never what is allowed: that is in the .tla.", *left_out,
              "Each state has at most #{Search::Result.grouped(calls.values.sum)} calls to try#{changes}."
            ].map { |line| "\\* #{line}" }
            lines += ["INIT Init", "NEXT Next", "\\* At most #{Search::Result.counted(@bounds.steps, "step")}. An app that can stop isn't a mistake.",
                      "CONSTRAINT Within_steps", "CHECK_DEADLOCK FALSE", "INVARIANTS", *invariants.map { |name| "  #{name}" }, "CONSTANTS", *ids]
            lines += @values.map { |name, values| values.all? { |one| plain?(one.value) } ? "  #{name} = {#{written(values)}}" : "  #{name} <- #{tried(name)}" }
            replaced = @scope.numbers.replaced.map { |name, number| number.negative? ? "  #{name} <- #{tried(name)}" : "  #{name} = #{number}" }
            small = @scope.numbers.replaced.to_h
            replaced += @scope.used.each_value.flat_map { |used| used.limits.map { |one| small.fetch(one.name).then { |number| number.negative? ? "  #{one.name} <-[#{used.name}] #{tried(one.name)}" : "  #{one.name} =[#{used.name}] #{number}" } } }
            lines += ["\\* Small numbers in the place of real ones.", *replaced] if replaced.any?
            "#{lines.join("\n")}\n"
          end

          # What isn't tried, since there would be too much, and what is still too much, as lines.
          def left_out
            # A value that says nothing of what it misses, such as an id of another kind, is named itself.
            plain = [] #: Array[String] # escape: Steep has to be told what an empty list is for.
            never = @left_out.group_by(&:first).filter_map do |name, all|
              constant = @scope.constants.find { |one| one.name == name }
              missed = constant ? @chooser.no_other(constant, @values.fetch(name)) : Array.new
              missed = all.filter_map(&:last).reverse.flat_map(&:missed) if missed.empty?
              itself = all.filter_map(&:last).reverse.select { |one| one.missed.empty? }
              plain << "  #{name}: #{written(itself)}" if itself.any? && (constant.nil? || missed.empty?)
              "  #{name}: #{missed.join(", ")}" if missed.any?
            end
            never.unshift("The code has a limit at these values or compares with them, and they aren't tried, since there would be too many calls:") if never.any?
            never += ["These values aren't tried, since there would be too many calls:", *plain] if plain.any?
            never += never_refuse
            few = @fewer.map { |kind| "  #{kind.ids}: #{at_once(kind)}" }
            few.unshift("Fewer ids than of the others, since other modules could change too much at once:") if few.any?
            many = calls.select { |_, count| count > MOST }.map { |name, count| "  #{name}: #{Search::Result.grouped(count)} calls" }
            many << "  Neighbours_change: #{Search::Result.grouped(changes)} changes" if changes > MOST_CHANGES
            many.unshift("Too many to try from one state, even so. Take out what isn't needed:") if many.any?
            large = @elsewhere.select { |_, missed| missed.any? }.map { |name, missed| "  #{name}: #{missed.join(", ")}" }
            if large.any?
              large.unshift("Of the values in the .cfg of other modules, not every one is tried here. Left out are:")
              large << "A call that needs one of these never runs here, so TLC says nothing about it, also when it finds no error."
            end
            few + never + large + few_texts + many
          end

          # The calls of each action from one state, by its name.
          def calls = @branches.to_h { |branch| [branch.action, calls_of(branch)] }

          # How many changes the environment can make at once.
          def changes = @any.map { |kind, records| (records_of(records) + 1)**per_kind(kind) }.reduce(1, :*)

          private

          # What this spec would try by itself for what its own flows leave open: only one of them may ask for a value.
          def own(borrowed, chooser)
            borrowed.fields.flat_map { |aggregate, field| chooser.of(Scope::Constant.new(name: borrowed.name, field:, hints: @records.hints(aggregate, field), within: true)) }
          end

          # With half of a flow, every value is tried with every other. So a text of another module gets two, the shortest and the longest, or as
          # many as there are ids of a kind, and each one that a spec writes out. One that nothing asks about gets one. What this module's own
          # flows leave open keeps all of its values.
          def take_few_texts(borrowed)
            halves = @scope.slice.flows.reject(&:own).map { |found| "#{@scope.called(found.flow)}_" }
            names = borrowed.select { |one| one.type == "STRING" && !one.own }.to_h { |one| [one.name, one.fields.any?] }
            names.merge!(@scope.constants.select { |one| one.field.type == String && one.name.start_with?(*halves) }.to_h { |one| [one.name, false] }) if halves.any?
            written = @scope.definitions.flat_map { |one| one.gsub(/\|-> "[^"]*"/, "").scan(/"([^"]*)"/) }.flatten | @scope.used.each_value.flat_map(&:texts)
            names.each do |name, open|
              all = @values.fetch(name)
              texts = all.map { |one| one.value.to_s }.sort_by { |text| [text.length, text] }
              # What a part leaves open can be empty as well as any other text.
              full = open || texts.all?(&:empty?) ? texts : texts.reject(&:empty?)
              alone = @texts&.unread?(name)
              kept = alone ? (texts.reject(&:empty?) | texts).first(1) : (texts & written) | [full.first, full.max_by(&:length)].compact
              kept |= ([*full, *("a".."z")].uniq - kept).first([(alone ? 1 : [2, @bounds.per_kind].max) - kept.size, 0].max.to_i)
              @values[name] = kept.map { |text| all.find { |one| one.value == text } || Values::Value.new(value: text, rank: 0) }
              @few[name] = all - @values.fetch(name)
            end
          end

          def few_texts
            alone, others = @few.partition { |name, _| @texts&.unread?(name) }
            left = others.select { |_, values| values.any? }.map { |name, values| "  #{name}: #{shown(values)}" }
            left.unshift("Only half of a flow is here, so fewer texts of other modules are tried than their own .cfg has. Left out are:") if left.any?
            left << "A mistake that needs one of these, or more different texts than are tried, isn't found here, also when TLC finds no error." if left.any?
            alone = alone.map { |name, _| "  #{name}: only #{shown(@values.fetch(name))}" }
            alone.unshift("One text each, since nothing in this spec asks about it, and no guard or rule that isn't followed is given it. Add others if the app reads it in another way:") if alone.any?
            left + alone
          end

          def shown(values) = values.map { |one| one.value.to_s.inspect }.join(", ")

          # The guards about one input that no value in the .cfg puts to the test. One that is dead looks the same.
          def never_refuse
            takes = @branches.flat_map(&:takes).map(&:size)
            guards = @scope.constants.select { |one| takes.include?(one.name) }.flat_map do |one|
              @chooser.never_refuse(one, @values.fetch(one.name)).map { |guard| "  #{one.name}: #{guard}" }
            end
            guards.any? ? ["These guards refuse none of the values that are tried:", *guards] : []
          end

          # A name of its own for each id, which TLC takes for a value that is equal to no other one.
          def self.id(kind, number) = "#{kind.variable}_id_#{number}"

          def per_kind(kind) = @fewer.include?(kind) ? at_once(kind) : @bounds.per_kind

          # The most records of this kind that one flow has to do with, by where their ids come from.
          def at_once(kind)
            most = @scope.slice.flows.map do |flow|
              flow.parts.each_with_index.select { |part, _| part.operation.aggregate == kind.aggregate }
                  .map { |part, at| part.takes[part.operation.id_name] || at }.uniq.size
            end
            [most.max.to_i, 1].max.clamp(1, @bounds.per_kind)
          end

          # Only the ids that the .cfg declares, now that some kinds have fewer. What that takes from the values of another module's .cfg
          # is left out too.
          def fewer(borrowed)
            all = @values
            @values = all.transform_values { |values| declared(values) }
            borrowed.each { |one| @elsewhere[one.name] |= (all.fetch(one.name) - @values.fetch(one.name)).flat_map(&:missed) }
          end

          # Without the ids of what this spec has no records of, or fewer of.
          def declared(values)
            known = [Values::OTHER, *@scope.kinds.values.flat_map { |kind| ["#{kind.variable}_id_elsewhere", *(1..per_kind(kind)).map { |number| Config.id(kind, number) }] }]
            kept = values.reject { |one| one.value.is_a?(Values::Named) && !known.include?(one.value.name) }
            kept.empty? ? [Values::Value.new(value: Values::Named.new(name: Values::OTHER), rank: 0)] : kept
          end

          def tried(name) = @tried[name] ||= @scope.names.take("#{name}_tried")
          def plain?(value)
            case value
            when String then value.match?(PLAIN)
            when Integer then value >= 0
            else true
            end
          end

          def written(values)
            all = values.map(&:value)
            all = all.all?(Integer) ? all.sort : all.sort_by { |value| [value.to_s.size, value.to_s] }
            all.map { |value| value.is_a?(String) ? Formula.quoted(value) : value }.join(", ")
          end

          def constant(size) = size.is_a?(String) ? size : nil

          def count(size)
            case size
            when String then @values.fetch(size).size
            when Integer then size
            else
              kind = @scope.kinds[size] if size
              # The ids of any kind, or of a kind that the spec doesn't have.
              kind ? per_kind(kind) + 1 : @scope.kinds.values.sum { |one| per_kind(one) + 1 } + 1
            end
          end

          def calls_of(branch) = [*branch.takes, *branch.opens].map { |take| count(take.size) }.reduce(1, :*)
          def records_of(fields) = fields.map { |size| count(size) }.reduce(1, :*)

          # Takes out the values that are needed the least, one at a time, until no action has too many calls. The environment comes
          # first: with fewer ids, there are fewer calls too.
          def trim
            names = @any.values.flatten.filter_map { |size| constant(size) }
            nil while changes > MOST_CHANGES && leave_one_out(names)
            # With fewer ids, fewer records change at once. That is said, and it is the last thing to give up.
            @fewer = @any.keys.select { |kind| at_once(kind) < @bounds.per_kind } if changes > MOST_CHANGES
            @branches.each do |branch|
              names = [*branch.takes, *branch.opens].filter_map { |take| constant(take.size) }
              nil while calls_of(branch) > MOST && leave_one_out(names)
            end
          end

          def leave_one_out(names)
            name = names.uniq.select { |one| @values.fetch(one).size > 1 }.max_by { |one| [@values.fetch(one).last&.rank.to_i, @values.fetch(one).size] } or return false

            @left_out << [name, @values.fetch(name).pop]
            true
          end

          # The ids that this store makes, and one from another store. Each is a name of its own.
          def ids
            lines = @scope.kinds.values.flat_map do |kind|
              ["  #{kind.ids} = {#{(1..per_kind(kind)).map { |number| Config.id(kind, number) }.join(", ")}}",
               "  #{kind.elsewhere} = {#{kind.variable}_id_elsewhere}"]
            end
            @scope.plain? ? [*lines, "  OtherKinds = {#{Values::OTHER}}"] : lines
          end
        end
      end
    end
  end
end
