# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Connection
        # The branches of `Operations` and `Environment`: each call that changes a record of this spec is there once, whole, as the
        # spec of the module that declares it has it (RFC 0016, "Flows"). A call can only be compared with a spec that this one
        # uses. Everything else is refused, and never taken as right.
        class Calls
          # A call: the module that declares it, and its name there.
          Named = Data.define(:home, :name) do
            # @implements Named

            def to_s = "#{home}!#{name}"
          end
          # A branch: `takes` has the set of each value it takes, by the action's own names, and `body` the action. `written`
          # is what the file has there.
          Branch = Data.define(:named, :line, :takes, :body, :kept, :written)
          # A call of Operations. `types` has, for each value that it takes from a constant, what the ASSUMEs say of that one, each with
          # its line: "Int" or "STRING". Any other value is an id.
          Asked = Data.define(:name, :line, :types)
          NEIGHBOURS = "Neighbours_change"
          OWN_WORDS = %w[NotFollowed NotCompared].freeze
          LATER = "Pinky can't work this out yet"
          FORM = "Pinky can't work out this form yet"
          LISTS = %w[Operations Environment].freeze
          # What a run starts from, which isn't a rule. pnk spec compares Spec with its one form.
          STARTS = %w[Init Spec].freeze
          TYPES = %w[Int STRING].freeze
          # What to write for an ASSUME that says anything else.
          ASSUMES = "write \\subseteq Int for a number or \\subseteq STRING for a text, and refuse what isn't allowed with an invalid_input condition"
          CALLS = [*LISTS, "Next"].freeze
          private_constant :STARTS, :CALLS, :TYPES, :NEIGHBOURS, :LISTS, :OWN_WORDS

          # `changed` has, for each call of the app's code, the aggregates that it changes, as Links::Owned, `touched` also those that it reads, and `statuses` the name and
          # the values of each one's status. `listed` are the rules in the .cfg of each spec.
          def initialize(spec, links, homes, changed, touched, statuses, listed)
            @listed = listed
            @touched = touched
            @statuses = statuses
            @spec = spec
            @links = links
            @changed = changed
            @homes = (homes | spec.modules.keys).sort_by { |home| [-home.size, home] }
            @whole = Expansion.new(spec)
            @kept = Expansion.new(spec, whole: false)
            @root = spec.root
            @shapes = Shapes.new(@whole, links, @root, statuses)
          end

          # `halves` compares the calls that this spec writes from their parts, or is nil when nothing can.
          def problems(halves = nil)
            @problems = []
            @remarks = []
            @halves = []
            @narrower = []
            refuse_own_words
            read = lists(@whole.root)
            theirs = used.to_h { |unit, place| [unit.name, lists(place)] }
            return @problems.uniq if @problems.any? # What can't be read has no other answer.

            all = read.values.flatten
            neighbours, all = all.partition { |branch| branch.named.name == NEIGHBOURS }
            all.group_by(&:named).each { |named, same| wrong(same.fetch(1), "#{shown(named)} is there #{same.size} times, and once is enough") if same.size > 1 }
            all = all.uniq(&:named)
            compare_lists(read)
            written = all.select { |branch| branch.named.home != @root.name && by_parts?(branch.named) }
            @halves = written.map(&:named)
            wrong_halves = halves && written.any? ? halves.problems(written) : written.to_h { |one| [one.named, [one.line, "has nothing to compare it with here. #{LATER}"]] }
            wrong_halves.each { |named, (line, problem)| wrong(line, "#{shown(named)} #{problem}") }
            all.each { |branch| look(branch) unless wrong_halves.key?(branch.named) }
            neighbours.each { |branch| can_run?(branch) && whole_effect(branch) }
            compare_assumptions(@whole.root, read)
            used.each { |unit, place| compare_assumptions(place, theirs.fetch(unit.name)) }
            compare_calls(all, theirs)
            compare_neighbours(neighbours)
            compare_with_code(all)
            name_absent_flows(read, theirs)
            name_absent_records(all)
            compare_rules
            compare_starts
            @problems.uniq
          end

          # The rules of the specs that this one uses which are about records that it doesn't have. It can't check them.
          def unchecked
            used.values.flat_map { |place| resting(place).map { |unit, one, _| "#{unit.name}!#{one.name}" } }.uniq
          end

          # The flows of other modules that this spec has only some parts of, and writes itself. For a spec without problems.
          def halves = @halves

          # Where Neighbours_change is narrower than what the export writes. For a spec without problems.
          def narrower = @narrower

          # What isn't wrong, and isn't checked either. The report names it.
          def remarks
            problems
            @remarks.uniq
          end

          # For a spec without problems.
          def asked
            said = @root.assumptions.flat_map do |one|
              number = @whole.of(one.body, @whole.root)
              # escape: Steep takes a pair for an Array of either.
              (@whole.operator?(number, "/\\") ? @whole.node(number).parts : [number]).map { |part| [part, one.line] } #: Array[[Integer, Integer]]
            end
            lists(@whole.root).fetch("Operations").map do |branch|
              constants = branch.takes.select { |_, set| @whole.node(set).form == :constant }
              types = constants.transform_values do |set|
                TYPES.flat_map do |type|
                  wanted = @whole.number(:operator, "\\subseteq", [set, @whole.number(:operator, type)])
                  # escape: Steep takes a pair for an Array of either.
                  said.filter_map { |number, line| [type, line] if number == wanted } #: Array[[String, Integer]]
                end
              end
              Asked.new(name: branch.named.name, line: branch.line, types:)
            end
          end

          private

          # These two say what Pinky can't see, so they have to mean the same everywhere.
          def refuse_own_words
            @spec.modules.each_value do |unit|
              unit.definitions.select { |one| OWN_WORDS.include?(one.name) }.each do |one|
                @problems << [unit.name, one.line, "it has a #{one.name} of its own: take Pinky's, with EXTENDS Pinky, or give this one another name"]
              end
            end
          end

          # A flow that only changes what other modules have is in the spec of the module that declares it, or in none whole.
          def name_absent_flows(read, theirs)
            { @root.name => read, **theirs }.each do |home, lists|
              has = lists.values.flatten.map(&:named)
              absent = @changed.select { |named, owned| named.home == home && !has.include?(named) && owned.none? { |one| one.home == home } }
              @remarks.concat(absent.map { |named, _| "#{named} is in the code and not in #{home}.tla, which is the one that can have it whole" })
            end
          end

          # A flow of this module that is here without what its code looks up elsewhere: the spec says something of its own in that place.
          def name_absent_records(here)
            here.each do |branch|
              next if branch.named.home != @root.name

              absent = @touched.fetch(branch.named, []).reject { |one| @root.variables.key?(@links.called(@root, one)) }
              next if absent.empty?

              @remarks << "#{branch.named.name} uses #{absent.map { |one| "#{one.home}'s #{one.name}" }.join(" and ")} in the code, and this spec has no such records"
            end
          end

          # The rules of a spec that read what this one doesn't have, each with what that is.
          def resting(place)
            own = place.unit.instances.select { |instance| @links.requirements?(instance.of) }.map { |instance| @whole.inside(instance, place) }
            [place, *own].flat_map do |at|
              found = at.unit.definitions.reject { |one| STARTS.include?(one.name) }.to_h do |one|
                [one, @whole.of(one.body, at.with(names: one.parameters.to_h { |name| [name, @whole.number(:taken, name)] }))]
              end
              asked = used_by(at.unit, at.unit.definitions.select { |one| LISTS.include?(one.name) })
              found.filter_map do |one, number|
                missing = @whole.missing(number)
                next if missing.empty? || set?(number) || CALLS.include?(one.name)

                [at.unit, one, missing] unless asked.include?(one.name) && (one.parameters.any? || action?(number))
              end
            end
          end

          # The definitions that these use, directly or not. What an action in the two lists takes from them is asked of the action.
          def used_by(unit, definitions)
            names = definitions.flat_map { |one| calls_in(one.body) }.uniq
            names.each { |name| names.concat(calls_in(unit.definitions.find { |one| one.name == name }&.body) - names) }
          end

          def calls_in(expression)
            return [] unless expression

            inner = (expression.parts + expression.definitions.map(&:body)).flat_map { |part| calls_in(part) }
            (expression.form == :call ? [expression.value.to_s, *inner] : inner).uniq
          end

          # An empty system keeps every rule, so none of this spec's may read what it doesn't have.
          def compare_rules
            resting(@whole.root).each { |unit, one, missing| @problems << [unit.name, one.line, "#{one.name} reads #{missing.join(", ")}, which this spec doesn't have, so it can't check it: take it out"] }
          end

          # The records of another module start as its own spec says. What this module's own start as is for conformance to compare.
          # Only those that reach it are compared: a spec between them may give it some as empty, since that one has none (#493). So
          # a spec that is reached in more than one way is compared on each of them.
          def compare_starts
            here = starts(@whole.root)
            every_way.each do |unit, place|
              given = unit.variables.keys.reject { |name| given_as_empty?(name, place) }
              variables = given.map { |name| @links.called(@root, @links.owner(unit, name)) } & @root.variables.keys
              theirs = starts(place).reject { |one| @whole.missing(one).any? }
              next if theirs.sort == here.select { |one| @whole.all(one).any? { |node| node.form == :variable && variables.include?(node.value) } }.sort

              wrong(@root.definitions.find { |one| one.name == "Init" } || 1, "Init says something else of #{variables.join(", ")} than the Init of #{unit.name}")
            end
          end

          # Whether a variable of another spec is given as empty where it is read, by this spec or one between them.
          def given_as_empty?(name, place)
            @whole.node(@whole.of(Spec::Expression.new(form: :variable, value: name, parts: [], definitions: [], line: 0), place)).form == :missing
          end

          def starts(place)
            definition, home = @whole.definition("Init", place)
            return [] unless definition && home

            number = @whole.of(definition.body, home)
            (@whole.operator?(number, "/\\") ? @whole.node(number).parts : [number]).uniq
          end

          # An input can be asked with every value of its type, which its ASSUME says. A narrower one hides what a call does with the rest
          # (RFC 0016, "The numbers allowed, compared and tried").
          def compare_assumptions(place, lists)
            any, home = @whole.definition("AnyId", place)
            types = TYPES.map { |type| @whole.number(:operator, type) } + (any && home ? [@whole.of(any.body, home)] : [])
            said = @whole.all_of(place.unit.assumptions.map { |one| @whole.of(one.body, place) }).then { |all| @whole.operator?(all, "/\\") ? @whole.node(all).parts : [all] }
            lists.values.flatten.each do |branch|
              # What a missing part of a half answers is asked with every value too.
              open = place.unit == @root && branch.named.home != @root.name ? open_sets(branch).flat_map { |set| @whole.reached(set).map { |one| ["a value", one] } } : Array.new
              [*branch.takes, *open].each do |name, set|
                next if @whole.node(set).form != :constant || @whole.node(set).value.to_s.match?(Links::IDS) || @whole.node(set).value == Links::OTHERS

                about = said.select { |one| @whole.reached(one).include?(set) }
                next if about.any? && about.all? { |one| types.any? { |type| one == @whole.number(:operator, "\\subseteq", [set, type]) } }

                @problems << [place.unit.name, branch.line, "#{shown(branch.named)} takes #{name} from a constant #{about.empty? ? "without an ASSUME" : "whose ASSUME is narrower than its type"}: #{ASSUMES}"]
              end
            end
          end

          # A call of a module whose spec isn't used here is seen only in the code.
          def compare_with_code(here)
            specs = [@root.name, *used.keys.map(&:name)]
            @changed.each do |named, owned|
              next if specs.include?(named.home) || here.any? { |one| one.named == named }

              held = owned.select { |one| specs.include?(one.home) }.map { |one| @links.called(@root, one) } & @root.variables.keys
              wrong(environment, "no branch for #{named}, which changes #{held.join(", ")} in the code: write its parts that this spec has the records of") if held.any?
            end
          end

          def wrong(at, problem) = @problems << [@root.name, at.is_a?(Integer) ? at : at.line, problem]

          # The line where a branch is missing.
          def environment = @root.definitions.find { |one| one.name == "Environment" }&.line || 1

          # Every spec that this one uses, directly or not, and one way to it.
          def used
            @used ||= begin
              found = Hash.new
              places = [@whole.root]
              places.each do |place|
                place.unit.instances.each do |instance|
                  next if found.key?(instance.of) || @links.requirements?(instance.of)

                  inner = @whole.inside(instance, place)
                  found[instance.of] = inner
                  places << inner
                end
              end
              found.to_h { |name, place| [@spec.modules.fetch(name), place] }
            end
          end

          # Every way to each spec that this one uses, directly or not. TLA+ has no circles, so there are few.
          def every_way
            # escape: Steep has to be told what an empty list is for.
            found = [] #: Array[[Spec::Unit, Expansion::Place]]
            places = [@whole.root]
            places.each do |place|
              place.unit.instances.reject { |instance| @links.requirements?(instance.of) }.each do |instance|
                inner = @whole.inside(instance, place)
                found << [@spec.modules.fetch(instance.of), inner]
                places << inner
              end
            end
            found
          end

          def named(unit, called)
            home, bang, name = called.rpartition("!")
            return Named.new(home: home.split("!").last.to_s, name:) unless bang.empty?

            home = @homes.find { |one| one != unit.name && called.start_with?("#{one}_") }
            home ? Named.new(home:, name: called.delete_prefix("#{home}_")) : Named.new(home: unit.name, name: called)
          end

          # In this spec's own words.
          def shown(named) = named.home == @root.name ? named.name : named.to_s

          def lists(place)
            check_next(place)
            LISTS.to_h { |list| [list, branches(list, place)] }
          end

          # A call beside the two lists would be compared with nothing, and a filter hides mistakes (RFC 0016, "Checking a spec").
          def check_next(place)
            found = place.unit.definitions.find { |one| one.name == "Next" }
            return if found && found.body.value == "\\/" && found.body.parts.map { |part| [part.form, part.value] }.sort == LISTS.sort.map { |list| [:call, list] }

            @problems << [place.unit.name, found&.line || 1, "Next has to be Operations \\/ Environment, and nothing else"]
          end

          def branches(list, place)
            definition, home = @whole.definition(list, place)
            unless definition && home
              @problems << [place.unit.name, 1, "it has no #{list}: write one, or #{list} == FALSE"]
              return Array.new
            end
            split(definition.body, home.unit).filter_map { |body| branch(body, home, list) }
          end

          # Its branches, also those that have a name together, such as Of_passes == A \/ B.
          def split(body, unit)
            named = unit.definitions.find { |one| one.name == body.value && one.parameters.empty? } if body.form == :call
            return split(named.body, unit) if named && named.body.value == "\\/" && split(named.body, unit).all? { |part| call?(part) }
            return [body] unless body.form == :operator && %w[FALSE \\/].include?(body.value)

            body.parts.flat_map { |part| split(part, unit) } # FALSE has none.
          end

          # Whether it is a call, after each \E.
          def call?(body) = body.form == :exists ? call?(body.parts.fetch(1)) : body.form == :call

          def branch(body, place, list)
            whole = body
            line = body.line
            # escape: Steep has to be told what an empty list is for.
            binds = [] #: Array[[String, Spec::Expression]]
            inner = body
            while inner.form == :exists
              binds << [inner.value.to_s, inner.parts.fetch(0)]
              inner = inner.parts.fetch(1)
            end
            inner = inner.parts.fetch(0) if inner.form == :operator && inner.value == "/\\" && inner.parts.size == 1
            definition, = @whole.definition(inner.value.to_s, place) if inner.form == :call
            given = inner.parts.map { |part| part.value if part.form == :parameter }
            unless definition && given.sort_by(&:to_s) == binds.map(&:first).sort
              @problems << [place.unit.name, line, "Pinky can't tell which call this branch of #{list} is: write \\E for each value it takes, then the action alone"]
              return
            end
            names = given.zip(definition.parameters).to_h
            takes, body = written(@whole, binds, names, inner, place)
            strange = @shapes.effects(body)
            return (@problems << [place.unit.name, line, "#{inner.value} #{strange}. #{FORM}"]) && nil if strange

            _, kept = written(@kept, binds, names, inner, place)
            Branch.new(named: named(place.unit, inner.value.to_s), line:, takes:, body:, kept:, written: whole)
          end

          # The set of each value that a branch takes, and its action. `names` has the action's own name for each.
          def written(expansion, binds, names, action, place)
            sets = binds.to_h do |name, set|
              taken = expansion.of(set, place)
              place = place.with(names: place.names.merge(name => expansion.number(:taken, names.fetch(name))))
              [names.fetch(name), taken]
            end
            [sets, expansion.of(action, place)]
          end

          # This module's own calls are in Operations, and what other modules do is in Environment.
          def compare_lists(read)
            read.fetch("Operations").each { |one| wrong(one, "#{one.named} is in Operations, and #{one.named.home} declares it: move it to Environment") if one.named.home != @root.name }
            read.fetch("Environment").each do |one|
              wrong(one, "#{shown(one.named)} is in Environment, and this module declares it: move it to Operations") if one.named.home == @root.name && one.named.name != NEIGHBOURS
            end
          end

          # What is asked of every branch: it can run, it takes ids that are made, and it changes another spec's records by that
          # spec's own parts.
          def look(branch)
            can_run?(branch) or return

            branch.takes.each { |name, set| ids(set).each { |problem| wrong(branch, "#{shown(branch.named)} takes #{name} from #{problem}") } }
            open_sets(branch).each { |set| ids(set).each { |problem| wrong(branch, "#{shown(branch.named)} takes a value from #{problem}") } }
            half = by_parts?(branch.named)
            compare_own_keeps(branch) if half
            narrow = open_sets(branch).find { |set| !@shapes.open?(set) } if half
            wrong(branch, "#{shown(branch.named)} takes what a missing part answers from fewer ids than a caller can give: write DOMAIN and …_elsewhere in its …Ids_given") if narrow
            whole_effect(branch)
            return if branch.named.home != @root.name && !half

            by_its_parts(branch)
            branch.takes.each do |name, set|
              next if half && @shapes.open?(set) # Halves has compared it with the one that the export writes.

              problem = @shapes.take(name, branch) if ids(set).empty?
              wrong(branch, "#{shown(branch.named)} takes #{name} #{problem}") if problem
            end
          end

          # Whether this spec has to write a call of another module itself, from its parts: no spec that it uses has the call, or that one has it
          # with records that aren't here. The parts about those are left out (RFC 0016, "Flows").
          def by_parts?(named)
            return false if named.home == @root.name || !@touched.key?(named)

            used.keys.none? { |unit| unit.name == named.home } || @touched.fetch(named).any? { |one| !here?(one) }
          end

          # The sets that an action takes a value from by itself.
          def open_sets(branch) = @whole.all(branch.body).select { |node| node.form == :exists }.map { |node| node.parts.fetch(0) }

          def here?(owned) = @root.variables.key?(@links.called(@root, owned))

          # With an empty system or an empty set in it, TLC never runs a call, or lets each one through, and says nothing.
          def can_run?(branch)
            needed = [branch.body, *branch.takes.values]
            nodes = needed.flat_map { |number| @whole.all(number) }
            values = nodes.select { |node| node.form == :nothing }.map { |node| node.value.to_s }.uniq.reject { |name| name.match?(Links::IDS) }
            missing = needed.flat_map { |number| @whole.missing(number) }.uniq - values
            if missing.any?
              wrong(branch, "#{shown(branch.named)} needs #{missing.join(", ")}, which this spec doesn't have: write its parts that this spec has the records of")
            elsif values.any?
              wrong(branch, "#{shown(branch.named)} never runs, since #{values.join(", ")} is given {}: give it values to try")
            end
            missing.empty? && values.empty?
          end

          # A new id comes from those that its own aggregate doesn't use yet, and any other id from those that are made.
          def ids(number)
            node = @whole.node(number)
            return node.value.to_s.end_with?("Ids") ? [not_made(node.value.to_s)] : [] if node.form == :constant
            return node.parts.flat_map { |part| ids(part) } unless @whole.operator?(number, "\\")

            free = node.parts.fetch(0)
            taken = node.parts.fetch(1)
            return ids(free) if @whole.node(taken).form == :set

            name = @whole.node(free).value.to_s
            wanted = Links.snake(name.delete_suffix("Ids"))
            from = @whole.node(taken)
            return [] if @whole.operator?(taken, "DOMAIN") && @whole.node(from.parts.fetch(0)).then { |of| of.form == :variable && of.value == wanted }

            ["#{name} without those of another aggregate: write #{name} \\ DOMAIN #{wanted}"]
          end

          # What to write in the place of every id of a kind.
          def not_made(name)
            variable = Links.snake(name.delete_suffix("Ids"))
            unless @root.variables.key?(variable)
              home = @links.home_of_ids(@root, variable)
              here = @links.called(@root, Links::Owned.new(home:, name: variable)) if home
              return "#{name}, and the ids of #{here} are called #{home}_#{name} here: use that name" if here && @root.variables.key?(here)

              return "#{name}, #{home ? "the ids of #{home}" : "ids"} that this spec has no records of: write AnyId_given"
            end

            "#{name}, which has ids that aren't made yet: write #{name} \\ DOMAIN #{variable} for a new record, or else DOMAIN #{variable} \\cup #{name}_elsewhere"
          end

          def effects(expansion, number) = [number, *expansion.node(number).parts.flat_map { |part| inner(expansion, part) }].select { |one| expansion.effect?(one) }.uniq

          # What is under a number, through what binds names and lists conditions.
          def inner(expansion, number)
            node = expansion.node(number)
            listed = node.form == :exists || expansion.operator?(number, "/\\") || expansion.operator?(number, "\\/")
            [number, *(listed ? node.parts.flat_map { |part| inner(expansion, part) } : [])]
          end

          # The variables that an action says something of, for each way that it can go.
          def ways(number)
            node = @whole.node(number)
            return [[@whole.changed(number)]] if @whole.effect?(number)
            return [node.parts.map { |one| @whole.node(one).value.to_s }] if node.form == :unchanged
            return ways(node.parts.fetch(1)) if node.form == :exists
            return node.parts.flat_map { |part| ways(part) } if @whole.operator?(number, "\\/") && @shapes.says?(number)
            return [[]] unless @whole.operator?(number, "/\\")

            node.parts.map { |part| ways(part) }.reduce { |all, more| all.flat_map { |one| more.map { |other| one + other } }.uniq }
          end

          # The variables of this spec that an action changes. What this spec doesn't have isn't its own.
          def changes(number)
            effects(@whole, number).map { |one| @whole.changed(one) }.uniq.sort & @root.variables.keys
          end

          # TLC stops at a variable that an action says nothing of, and says nothing when an action does it twice.
          def whole_effect(branch)
            ways = ways(branch.body)
            left = ways.flat_map { |said| @root.variables.keys - said }.uniq
            twice = ways.flat_map { |said| said.tally.select { |_, count| count > 1 }.keys }.uniq
            wrong(branch, "#{shown(branch.named)} doesn't say what happens to #{left.join(", ")}") if left.any?
            wrong(branch, "#{shown(branch.named)} says twice what happens to #{twice.join(", ")}") if twice.any?
          end

          def by_its_parts(branch)
            specs = used.keys.map(&:name)
            hidden = changes(branch.body) - effects(@kept, branch.kept).map { |one| @kept.changed(one) }
            wrong(branch, "#{shown(branch.named)} changes #{hidden.join(", ")} by a whole call of another spec: use the parts that it has for a flow") if hidden.any?
            effects(@kept, branch.kept).each do |effect|
              variable = @kept.changed(effect)
              home = @links.owner(@root, variable).home
              next unless specs.include?(home)
              next if made_by?(home, variable, @kept.node(effect).parts.fetch(1))

              wrong(branch, "#{shown(branch.named)} changes #{variable} in a way of its own: use the parts that #{home} has for it, such as #{home}!…_after")
            end
            calls = @kept.all(branch.kept).select { |node| node.form == :call && !node.home.empty? && node.parts.any? }
            keeps, calls = calls.partition { |node| node.name.end_with?("_keeps") }
            keeps.each do |node|
              next compare_kept(node) if keeps?(node) && asked_for(branch.kept).include?(node)

              wrong(branch, "#{shown(branch.named)} uses #{node.home}!#{node.name} on something else than a state and what #{node.name.delete_suffix("keeps")}after makes of it, given the same")
            end
            calls.each do |node|
              variable = part_of(node)
              wrong(branch, "#{shown(branch.named)} gives #{node.home}!#{node.name} something else than one id that it takes or was answered") if node.parts.size > 1 && !one_id?(node.parts.fetch(1))
              next if variable && made_by?(node.home, variable, node.parts.fetch(0))

              wrong(branch, "#{shown(branch.named)} uses #{node.home}!#{node.name} on something else than #{variable || "the records of one aggregate, which its second parameter names, such as pass_id for pass"}")
            end
            kept = effects(@kept, branch.kept).flat_map { |effect| @kept.all(@kept.node(effect).parts.fetch(1)) }
            calls.select { |node| node.name.end_with?("_after") && !kept.include?(node) }.each do |node|
              wrong(branch, "#{shown(branch.named)} uses #{node.home}!#{node.name} and keeps nothing of it: write #{part_of(node) || "its variable"}' = …")
            end
            allowed, others = calls.partition { |node| node.name.end_with?("_allowed") }
            allowed &= asked_for(branch.kept) # One inside a ~ or a \/ isn't asked.
            others.each do |node|
              asked = allowed.any? { |one| one.home == node.home && node.name.start_with?(one.name.delete_suffix("allowed")) && node.parts.first(one.parts.size) == one.parts }
              wrong(branch, "#{shown(branch.named)} uses #{node.home}!#{node.name} without its _allowed, given the same") unless asked
            end
          end

          # UseRide_keeps(before, after, pass_id): what stands for something that couldn't be followed keeps the rules about it.
          # That is open only when it comes from the set that the part has for it.
          def keeps?(node)
            before, after, *given = node.parts
            made = @kept.node(after) if after
            open = made ? made.parts.drop(given.size + 1).map { |one| @kept.node(one) } : Array.new
            return false unless open.all? { |one| one.form == :bound && from_part?(@kept.node(one.parts.fetch(0)), node) }

            made && made.home == node.home && made.name == "#{node.name.delete_suffix("keeps")}after" && made.parts.first(given.size + 1) == [before, *given]
          end

          def from_part?(set, node)
            set.form == :call && set.home == node.home && set.name.start_with?("#{node.name.delete_suffix("keeps")}any_") && every?(written_out(set), node)
          end

          # Every status, or something from the values to try. What the limits of a field are, only the code knows.
          def every?(number, node)
            texts = @kept.all(number).select { |one| one.form == :text }.map { |one| one.value.to_s }
            @kept.all(number).any? { |one| one.form == :constant } || (@statuses[@links.owner(@root, part_of(node).to_s)]&.fetch(1) || []).then { |all| all.any? && (Array(all) - texts).empty? }
          end

          # The same for the _keeps that a half has from this spec, of a part of its own or of a copy.
          def compare_own_keeps(branch)
            action, = @whole.definition("#{branch.named.home}_#{branch.named.name}", @whole.root)
            calls_in(action&.body).select { |name| name.end_with?("_keeps") && !name.include?("!") }.each do |name|
              keeps, place = @whole.definition(name, @whole.root)
              next unless keeps && place

              owned = Links::Owned.new(home: named(@root, name).home, name: keeps.parameters.at(2).to_s.delete_suffix("_id"))
              variable = Spec::Expression.new(form: :variable, value: @links.called(@root, owned), parts: [], definitions: [], line: 0)
              next wrong(branch, "Pinky can't tell what #{name} is about") unless @root.variables.key?(variable.value.to_s)

              line, problem = Keeping.new(@whole, @listed[@root.name]).problem(name.delete_suffix("_keeps"), variable, place)
              wrong(line, problem) if line && problem
            end
          end

          # What a _keeps says is compared where it is written, in the other spec.
          def compare_kept(node)
            unit, place = used.find { |one, _| one.name == node.home } || raise(ArgumentError, "no spec #{node.home}")
            part = node.name.delete_suffix("_keeps")
            id = unit.definitions.find { |one| one.name == node.name }&.parameters&.at(2).to_s
            variable = Spec::Expression.new(form: :variable, value: id.delete_suffix("_id"), parts: [], definitions: [], line: 0)
            return @problems << [unit.name, 1, "Pinky can't tell what #{node.name} is about"] unless unit.variables.key?(variable.value.to_s)

            line, problem = Keeping.new(@whole, @listed[unit.name]).problem(part, variable, place)
            @problems << [unit.name, line, problem] if line && problem
          end

          # Whether this is one id that the branch takes, that it was answered, or that is left open.
          def one_id?(number)
            node = @kept.node(number)
            case node.form
            when :taken then true
            when :bound then open?(node.parts.fetch(0))
            when :field then named_by?(opened(node.parts.fetch(0)), node.value)
            when :call then node.parts.size > 1 && one_id?(node.parts.fetch(1))
            else false
            end
          end

          # Whether this field of a record is one id: of a stored record, or by what is written there in one that is made or answered.
          def named_by?(record, field)
            return one_id?(record.parts.fetch(1)) if record.form == :apply

            at = record.value.index(field) if record.form == :record && record.value.is_a?(Array)
            at ? one_id?(record.parts.fetch(at)) : false
          end

          # Ids that are left open come from all those that there are, or from a list in which each is one id by the same rule.
          def open?(number)
            node = @kept.node(number)
            return node.value.to_s.match?(Links::IDS) || node.value == Links::OTHERS if node.form == :constant
            return node.parts.any? && node.parts.all? { |part| one_id?(part) } if node.form == :set
            return node.parts.all? { |part| open?(part) } if @kept.operator?(number, "\\cup")
            return state?(node.parts.fetch(0)) if @kept.operator?(number, "DOMAIN")

            node.form == :call && node.parts.empty? && open?(written_out(node))
          end

          # The records of an aggregate, as they are or after a part.
          def state?(number)
            node = @kept.node(number)
            return true if node.form == :variable || (node.form == :call && node.name.end_with?("_after"))

            (node.form == :except || @kept.operator?(number, "@@")) && state?(node.parts.fetch(0))
          end

          # What a definition of another spec says, and anything else as it is.
          def opened(number) = @kept.node(number).then { |node| node.form == :call ? @kept.node(written_out(node)) : node }

          def written_out(call)
            place = used.find { |unit, _| unit.name == call.home }&.last || raise(ArgumentError, "no spec #{call.home}")
            definition, home = @kept.definition(call.name, place)
            raise ArgumentError, "no #{call.name} in #{call.home}" unless definition && home

            @kept.of(definition.body, home.with(names: definition.parameters.zip(call.parts).to_h))
          end

          # The variable that a part of another spec is about. Its second parameter is the id of its aggregate, by which the export and
          # RFC 0016 name it: UseRide_after(before, pass_id) is about pass.
          def part_of(node)
            unit = @spec.modules.fetch(node.home)
            id = unit.definitions.find { |one| one.name == node.name }&.parameters&.at(1).to_s
            @links.called(@root, Links::Owned.new(home: unit.name, name: id.delete_suffix("_id"))) if id.end_with?("_id") && unit.variables.key?(id.delete_suffix("_id"))
          end

          # What has to hold for a step, each on its own.
          def asked_for(number)
            node = @kept.node(number)
            return node.parts.flat_map { |part| asked_for(part) } if @kept.operator?(number, "/\\")

            node.form == :exists ? asked_for(node.parts.fetch(1)) : [node]
          end

          def made_by?(home, variable, number)
            node = @kept.node(number)
            return node.value == variable if node.form == :variable

            node.form == :call && node.home == home && node.name.end_with?("_after") && made_by?(home, variable, node.parts.fetch(0))
          end

          # Each call that a spec has for its records is here, as the spec of the module that declares it has it.
          def compare_calls(here, theirs)
            expected = theirs.flat_map { |name, lists| lists.fetch("Operations").select { |one| one.named.home == name } }.to_h { |one| [one.named, one] }
            wanted = theirs.values.flat_map(&:values).flatten.reject { |one| one.named.name == NEIGHBOURS }.group_by(&:named)
            wanted.each do |named, same|
              changed = same.flat_map { |one| changes(one.body) }.uniq
              found = here.find { |one| one.named == named }
              left = changed - (found ? changes(found.body) : [])
              next if left.empty?
              next wrong(environment, "no branch for #{shown(named)}, which changes #{left.join(", ")}") unless found

              wrong(found, "#{shown(named)} leaves #{left.join(", ")} as it is, and the spec that has it says that #{shown(named)} changes it")
            end
            here.each { |one| compare(one, expected[one.named], theirs.key?(one.named.home)) if one.named.home != @root.name && !by_parts?(one.named) }
          end

          def compare(here, theirs, used)
            name = here.named.to_s
            return wrong(here, "#{name} is a call of #{here.named.home}, whose spec this one doesn't use, so there is nothing to compare it with. #{LATER}") unless used
            return wrong(here, "#{here.named.home} has no #{here.named.name} in its Operations") unless theirs
            return if @whole.missing(here.body).any? || !can_run?(theirs.with(line: here.line))

            if here.takes.keys.sort != theirs.takes.keys.sort
              return wrong(here, "#{name} calls its values #{here.takes.keys.join(", ")}, and #{here.named.home} calls them #{theirs.takes.keys.join(", ")}: use those names")
            end

            here.takes.each { |taken, set| wrong(here, "#{name} takes #{taken} from another set than in #{here.named.home}") if theirs.takes[taken]&.then { |one| made(one) } != set }
            return if bare(here.body) == bare(theirs.body)

            wrong(here, "#{name} isn't what #{here.named.home} says it is: write #{name} for it, and UNCHANGED for the other variables")
          end

          # The set that another spec takes a value from, with the ids of this one that are made. OtherKinds gives it all of them.
          def made(number)
            return number unless @whole.operator?(number, "\\cup")

            @whole.union(@whole.node(number).parts.map do |part|
              name = @whole.node(part).value.to_s
              variable = Links.snake(name.delete_suffix("Ids"))
              next part unless @whole.node(part).form == :constant && name.end_with?("Ids") && @root.variables.key?(variable)

              @whole.number(:operator, "DOMAIN", [@whole.number(:variable, variable)])
            end)
          end

          # Without what it leaves as it is, since a spec only speaks of its own variables.
          def bare(number)
            return @whole.all_of(@whole.node(number).parts.map { |part| bare(part) }.reject { |part| @whole.node(part).form == :unchanged }) if @whole.operator?(number, "/\\")

            node = @whole.node(number)
            node.form == :exists ? @whole.number(:exists, nil, [node.parts.fetch(0), bare(node.parts.fetch(1))]) : number
          end

          # The records of modules that have no spec: any of them may change at once.
          def compare_neighbours(found)
            specs = [@root.name, *used.keys.map(&:name)]
            without = (@root.variables.keys - @links.outside(@root)).reject { |variable| specs.include?(@links.owner(@root, variable).home) }
            if found.empty?
              wrong(environment, "nothing says what else changes #{without.join(", ")}: #{NEIGHBOURS} does, in Environment, since no spec that this one uses has them") if without.any?
              return
            end
            wrong(found.fetch(1), "#{NEIGHBOURS} is there #{found.size} times, and once is enough") if found.size > 1
            changed = changes(found.fetch(0).body)
            left = without - changed
            more = changed - without
            wrong(found.fetch(0), "#{NEIGHBOURS} leaves out #{left.join(", ")}") if left.any?
            wrong(found.fetch(0), "#{NEIGHBOURS} changes #{more.join(", ")}, whose own spec says what can happen to them") if more.any?
            return if left.any? || more.any?

            strange, said, narrower = @shapes.neighbours(found.fetch(0).body, without)
            return wrong(found.fetch(0), "#{NEIGHBOURS} #{strange}. #{FORM}") if strange

            definition = @root.definitions.find { |one| one.name == NEIGHBOURS }
            lines = definition ? @shapes.beyond(definition) : Array.new
            @narrower = [*narrower, *lines.map { |line| "says more of the new records than the rules of their aggregates, at line #{line}, and other modules may not keep it" }]
            @remarks.concat([*said, *@narrower].map { |one| "#{NEIGHBOURS} #{one}" })
          end

          # What says what happens in a step.
          def action?(number) = @whole.all(number).any? { |one| %i[primed unchanged].include?(one.form) }

          # A set of ids or of records, or the list of the variables. With nothing in it, it says nothing that is true or false.
          def set?(number)
            node = @whole.node(number)
            %i[set record_set functions tuple missing nothing].include?(node.form) || (node.form == :operator && %w[\\cup \\cap \\ DOMAIN SUBSET].include?(node.value))
          end
        end
      end
    end
  end
end
