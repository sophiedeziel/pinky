# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Evaluator
        # The values of TLA+, as Ruby has them. TLA+ has no types, so 1 = "a" is neither true nor false. TLC stops there, and
        # here it is Unclear, where Ruby would say false.
        module Values
          # It has no value. `found` is the value that it is about, if any.
          class Unclear < StandardError
            attr_reader :found

            def initialize(what, found = nil)
              super(what)
              @found = found
            end
          end

          def self.unclear(what, found = nil) = raise(Unclear.new(what, found))

          # The kinds of values, each with the words for it. No two of them are ever compared.
          def self.kind(value)
            case value
            when Integer then "a number"
            when String then "a text"
            when true, false then "TRUE or FALSE"
            when Id then "an id"
            when Group then "a set"
            when Function then "a function or a record"
            else raise ArgumentError, "a #{value.class} is no value of TLA+"
            end
          end

          # A number or a text as it is, and any other value by its kind.
          def self.called(value) = value.is_a?(Integer) || value.is_a?(String) ? value.inspect : kind(value)

          def self.number(value) = value.is_a?(Integer) ? value : wrong(value, "a number")
          def self.text(value) = value.is_a?(String) ? value : wrong(value, "a text")
          def self.truth(value) = value == true || (value != false && wrong(value, "TRUE or FALSE"))
          def self.group(value) = value.is_a?(Group) ? value : wrong(value, "a set")
          def self.function(value) = value.is_a?(Function) ? value : wrong(value, "a function or a record")
          def self.wrong(value, wanted) = unclear("#{kind(value)} where TLA+ needs #{wanted}")

          # Whether two values are equal. Every part is compared, also after a difference, so that a mistake shows whatever the order.
          def self.same?(one, other)
            alike([one, other])
            return one.same?(other) if one.is_a?(Group) && other.is_a?(Group)
            return one.same?(other) if one.is_a?(Function) && other.is_a?(Function)

            one == other
          end

          # The values, when they are all of one kind.
          def self.alike(values)
            kinds = values.map { |value| kind(value) }.uniq
            unclear("#{kinds.take(2).join(" compared with ")}, which TLA+ doesn't define") if kinds.size > 1
            values
          end

          # `value` with what the block makes of what is at `path`. To TLA+, a path that leads nowhere changes nothing, so a
          # field with a spelling mistake would look like one that stays the same.
          def self.changed(value, path, &)
            return yield(value) if path.empty?

            key = path.fetch(0)
            rest = path.drop(1)
            function = function(value)
            unclear("an EXCEPT for something that isn't there: #{called(key)}", key) unless function.has?(key)

            function.put(key, changed(function.at(key), rest, &))
          end

          # A function: the value of each member of its domain. A record is one from the names of its fields.
          class Function
            # `pairs` can't have a key twice.
            def initialize(pairs)
              Values.alike(pairs.keys)
              @pairs = pairs.freeze
            end

            attr_reader :pairs

            def values = pairs.values
            def domain = Group.of(pairs.keys)
            def has?(key) = pairs.any? { |one, _| Values.same?(one, key) }

            def at(key)
              pair = pairs.find { |one, _| Values.same?(one, key) } or Values.unclear("a function or a record that has nothing for #{Values.called(key)}", key)
              pair.fetch(1)
            end

            # The same function with another value for `key`, which it has.
            def put(key, value) = Function.new(pairs.to_h { |one, old| [one, Values.same?(one, key) ? value : old] })

            # f @@ g: this one, and `other` where this one has nothing.
            def over(other) = other.under(self)

            # The same, asked of the one on the right.
            def under(other) = Function.new(other.pairs.merge(pairs.reject { |key, _| other.has?(key) }))

            def same?(other)
              pairs.size == other.pairs.size && pairs.keys.all? { |key| other.has?(key) } && pairs.map { |key, value| Values.same?(value, other.at(key)) }.all?
            end
          end

          # A set: whether it has a value, and its members where they can be gone over.
          class Group
            # The most members that are gone over one by one.
            MOST = 1_000

            # `list` gives the members, and the block says whether the set has a value. `known` are the
            # members that show its kind before it is gone over: all that a spec writes out, or the first of a range. It is nil
            # for any other set, such as Nat or what \cap leaves, and for what is joined with one.
            def initialize(list, known = nil, &has)
              @list = list
              @known = known
              @has = has
            end

            attr_reader :known

            def has?(value) = @has.call(value)
            # Its members, each of them once.
            def list = @list.call

            # The set of these values.
            def self.of(values)
              Values.alike(values)
              new(-> { distinct(values) }, values) { |value| values.map { |one| Values.same?(one, value) }.any? }
            end

            def self.range(first, last)
              return of([]) if last < first

              new(-> { few(last - first + 1) || (first..last).to_a }, [first]) { |value| Values.number(value).then { |number| number >= first && number <= last } }
            end

            # Every set made of members of `group`.
            def self.subsets(group)
              list = lambda do
                members = group.list
                few(1 << members.size)
                (0..members.size).flat_map { |size| members.combination(size).map { |some| of(some) } }
              end
              new(list) { |value| Values.group(value).within?(group) }
            end

            # [S -> T].
            def self.functions(from, to)
              list = -> { every(from.list.to_h { |key| [key, to] }) }
              new(list) { |value| Values.function(value).then { |one| one.domain.same?(from) && one.values.map { |result| to.has?(result) }.all? } }
            end

            # [name: S, …], with a set for each name.
            def self.records(sets)
              names = of(sets.keys)
              new(-> { every(sets) }) { |value| Values.function(value).then { |one| one.domain.same?(names) && sets.map { |name, set| set.has?(one.at(name)) }.all? } }
            end

            # Every function that takes the value of each key from its set.
            def self.every(sets)
              lists = sets.values.map(&:list)
              few(lists.map(&:size).reduce(1, :*))
              first, *rest = lists
              # escape: an empty list doesn't say what it will hold.
              all = first ? first.product(*rest) : [[]] #: Array[Array[value]]
              all.map { |values| Function.new(sets.keys.zip(values).to_h) }
            end

            def self.few(count) = (Values.unclear("a set of more than #{MOST} members, gone over one by one") if count > MOST)

            def self.distinct(values)
              return values.uniq if values.none? { |one| one.is_a?(Group) || one.is_a?(Function) }

              # escape: an empty list doesn't say what it will hold.
              none = [] #: Array[value]
              values.each_with_object(none) { |one, kept| kept << one unless kept.any? { |other| Values.same?(one, other) } }
            end
            private_class_method :every, :few

            # A set of numbers or texts that has no end.
            def self.endless(name, &) = new(-> { Values.unclear("every member of #{name}, which has no end") }, &)
            private_class_method :endless

            INTEGERS = endless("Int") { |value| Values.number(value) && true }
            NATURALS = endless("Nat") { |value| Values.number(value) >= 0 }
            TEXTS = endless("STRING") { |value| Values.text(value) && true }

            # Both sides are asked each time, so that a value of another kind shows whatever the order. Two kinds that are known
            # show as soon as the set is made, as in TLC: also when nobody asks for a member, as in {} \subseteq ({1} \cup {"a"}).
            def union(other)
              ours = known
              theirs = other.known
              Group.new(-> { Group.distinct(Values.alike(list + other.list)) }, (Values.alike(ours + theirs) if ours && theirs)) { |value| [has?(value), other.has?(value)].any? }
            end

            def intersection(other) = Group.new(-> { list.select { |one| other.has?(one) } }) { |value| [has?(value), other.has?(value)].all? }
            def difference(other) = Group.new(-> { list.reject { |one| other.has?(one) } }) { |value| [has?(value), !other.has?(value)].all? }
            def within?(other) = list.map { |one| other.has?(one) }.all?
            def same?(other) = within?(other) && other.within?(self)
            def size = list.size
          end
        end
      end
    end
  end
end
