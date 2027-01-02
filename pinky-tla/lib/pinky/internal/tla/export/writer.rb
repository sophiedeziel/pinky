# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # Puts the parts of a spec together, in the order that TLA+ needs: each name before it is used.
        class Writer
          def initialize(slice, modules, code, bounds, used = [], notes = [], read = nil)
            @read = read
            @notes = notes
            @slice = slice
            @modules = modules
            @bounds = bounds
            @scope = Scope.new(slice, code, used)
            @records = Records.new(@scope)
            @operations = Operations.new(@scope, @records)
            @actions = Actions.new(@scope, @operations)
            @name = Names.check(slice.aggregate.name.to_s.rpartition("::").first.gsub("::", "_"))
            taken = [*Tools::STANDARD, *Tools::CLASSES, Tools::PINKYS].find { |theirs| theirs.casecmp?(@name) } or return
            raise NoAnswer.new("The spec of #{@name} would be #{@name}.tla, and #{taken} comes with TLC or Pinky.", "give the module another name.")
          end

          # No two sets share an id.
          def self.assumptions(sets)
            sets.each_with_index.filter_map do |set, at|
              others = sets.drop(at + 1)
              next if others.empty?

              "ASSUME #{set} \\cap #{others.size == 1 ? others.first : "(#{others.join(" \\cup ")})"} = {}"
            end
          end

          # Every set of ids.
          def self.sets(scope) = scope.kinds.values.flat_map { |kind| [kind.ids, kind.elsewhere] } + (scope.plain? ? ["OtherKinds"] : [])

          # The ids that a caller can give, of each kind and of any.
          def self.given(scope)
            kinds = scope.kinds.values
            own = kinds.reject { |kind| scope.used_for(kind.aggregate) }.map { |kind| "#{kind.given} == DOMAIN #{kind.variable} \\cup #{kind.elsewhere}" }
            scope.plain? ? [*own, "AnyId_given == #{[*kinds.map(&:given), "OtherKinds"].join(" \\cup ")}"] : own
          end

          # A branch of Operations or Environment.
          def self.branch(branch)
            call = "#{branch.action}#{"(#{branch.takes.map(&:parameter).join(", ")})" if branch.takes.any?}"
            return call if branch.takes.empty?

            # A new id can be taken from what another one leaves, so each set comes after the names in it.
            free, bound = branch.takes.partition { |take| branch.takes.none? { |other| take.set.match?(/[{ ]#{other.parameter}[,}]/) } }
            groups = [free, *bound.map { |take| [take] }].reject(&:empty?)
            line = [*groups.map { |takes| "\\E #{takes.map { |take| "#{take.parameter} \\in #{take.set}" }.join(", ")} :" }, call].join(" ")
            line.size > 110 ? line.gsub(/ : (?=\\E|\w+[(]|\w+\z)/, " :\n  ").gsub(/, (?=\w+ \\in )/, ",\n   ") : line
          end

          def export
            check_names
            @slice.flows.reject(&:own).group_by { |found| @scope.used_for(found.flow) }.each { |used, all| used&.written_here(all.map { |found| Names.short(found.flow) }) }
            variables = @scope.kinds.values.map(&:variable)
            @notes += @scope.used.each_value.flat_map { |used| used.unchecked(variables) }
            elsewhere = @scope.used.each_value.flat_map(&:environment)
            @notes += ["What other modules do is here from the code, or from their own specs. What these lines say of it isn't used or checked here:", *elsewhere] if elsewhere.any?
            @records.write_sets
            write_operations
            own = branches(@slice.flows.select(&:own), @slice.operations)
            @scope.used.each_value(&:own_flows_are_written)
            others = calls_of_others + branches(@slice.flows.reject(&:own), [])
            outside = @scope.neighbours
            remark_on_what_isnt_whole(outside)
            any = outside.any? ? @records.write_neighbours(levels(outside)) : Hash.new
            write_next(own, others, outside.any?)
            invariants = @records.write_invariants + rules_of_others
            @scope.plain! if borrowed.any? { |one| one.type == "AnyId" }
            config = Config.new(@scope, @records, own + others, any, @bounds, texts)
            tried = config.definitions
            cfg = config.text(invariants)
            Export.new(name: @name, tla: text(tried), cfg:, gaps: @scope.gaps, remarks: @scope.remarks, untried: config.left_out, notes: @notes, uses: @scope.used.each_value.map(&:file))
          end

          private

          # In a spec with half of a flow, what is done with the texts of other modules, as this spec will say it.
          def texts
            read = @read
            Texts.new(read.call(text([])), @modules) if read && @slice.flows.any? { |flow| flow.callable && !@slice.whole?(flow) }
          end

          # Every operation that an action needs is written before the actions.
          def write_operations
            parts = @slice.flows.flat_map { |flow| flow.parts.map(&:operation) }
            used = @slice.operations.map(&:operation) | parts.select { |operation| @slice.holds?(operation.aggregate) }
            used.reject { |operation| @scope.used_for(operation) }.each do |operation|
              @operations.parts(operation) if @operations.apart?(operation)
              @operations.write_ensures(operation)
            end
          end

          # An action for each flow and operation that can be called.
          def branches(flows, operations)
            writing = operations.reject { |found| found.operation.verb == :reads }
            idle = [*flows.reject(&:callable).map(&:flow), *writing.reject { |found| found.callable || @slice.links.key?(found.operation) }.map(&:operation)]
            @scope.remark("Nothing can call #{idle.join(", ")}: not exposed, so not here.") if idle.any?
            writing.select(&:callable).map { |found| @actions.operation(found.operation) } + flows.select(&:callable).map { |found| @actions.flow(found) }
          end

          # What the modules whose specs this one uses do by themselves, each as its own spec has it.
          def calls_of_others
            variables = @scope.kinds.values.map(&:variable)
            @scope.used.each_value.flat_map do |used|
              used.calls(variables).map do |action, takes|
                rest = used.silent(variables)
                given = takes.map(&:first)
                name = @scope.define(@scope.names.take("#{used.name}_#{action}"), given, "#{used.word(action)}#{"(#{given.join(", ")})" if given.any?} /\\ UNCHANGED <<#{rest.join(", ")}>>")
                Actions::Branch.new(action: name, takes: takes.map { |parameter, set| Actions::Take.new(parameter:, set:, size: size(set)) }, opens: used.inner(action) { |set| size(set) })
              end
            end
          end

          # How many values a set of another spec has: a constant's, or the ids of a kind, or those of any.
          def size(set)
            kind = @scope.kinds.values.find { |one| set == one.given || set.start_with?("#{one.ids} \\ ") }
            return kind.aggregate if kind
            return set if @scope.used.each_value.any? { |used| used.takes?(set) }

            @scope.plain! if set == "AnyId_given"
            nil
          end

          def rules_of_others
            variables = @scope.kinds.values.map(&:variable)
            @scope.used.each_value.flat_map { |used| used.rules(variables).map { |rule| @scope.define(@scope.names.take("#{used.name}_#{rule}"), [], used.word(rule)) } }
          end

          def write_next(own, others, neighbours)
            @scope.define("Operations", [], any(own.map { |branch| Writer.branch(branch) }))
            @scope.define("Environment", [], any(others.map { |branch| Writer.branch(branch) } + (neighbours ? ["Neighbours_change"] : [])))
            @scope.define("Next", [], "Operations \\/ Environment")
            @scope.define("Within_steps", [], "TLCGet(\"level\") <= #{@bounds.steps}")
          end

          def any(branches) = branches.empty? ? "FALSE" : Formula.lines("\\/", branches)

          # What else can make a run of this spec differ from the app's.
          def remark_on_what_isnt_whole(outside)
            half = @slice.flows.select { |flow| flow.callable && !@slice.whole?(flow) }.map(&:flow)
            @scope.remark("Only the parts that touch these records are here, of #{half.join(", ")}. A rule can look broken when the whole flow would refuse.") if half.any?
            @scope.remark("What else other modules do to #{outside.join(", ")} is replaced by Neighbours_change.") if outside.any?
          end

          # Whether each rule of these aggregates is proved.
          def levels(kinds)
            all = @modules.flat_map do |mod|
              # escape: only a private method of the module knows its private constants.
              mod.__send__(:_inside).select { |name| mod.const_defined?(name, false) }.map { |name| mod.const_get(name, false) }
            end
            writing = all.select { |one| one.is_a?(Class) && one < Pinky::Operation && one.verb != :reads }.uniq
            kinds.flat_map do |kind|
              own = writing.select { |operation| operation.aggregate == kind }
              kind.invariants.map { |rule| [rule, @scope.code.proved?(rule, own)] }
            end.to_h
          end

          def text(tried)
            ids = @scope.kinds.values
            sets = Writer.sets(@scope)
            variables = ids.map(&:variable)
            [
              "---- MODULE #{@name} ----", *header, "EXTENDS #{uses.join(", ")}",
              "CONSTANTS\n  #{(sets + @scope.constants.map(&:name) + borrowed.map(&:name)).join(",\n  ")}", *Writer.assumptions(sets),
              *of_type(String, "STRING"), *of_type(Integer, "Int"),
              *borrowed.reject { |one| one.type == "AnyId" }.map { |one| "ASSUME #{one.name} \\subseteq #{one.type}" },
              "VARIABLES #{variables.join(", ")}", "", *@scope.used.each_value.flat_map { |used| [*used.instance(variables, sets).split("\n"), ""] },
              *@scope.numbers.definitions, *tried, *any_id(sets), *Writer.given(@scope), "",
              "Init ==", *variables.map { |name| "  /\\ #{name} = <<>>" }, "",
              @scope.definitions.join("\n\n"), "===="
            ].join("\n").concat("\n")
          end

          # The modules that the definitions need. The one of Pinky comes with #180, so a spec that doesn't need it can run without it.
          def uses
            written = @scope.definitions.map { |text| text.gsub(/^\s*\\\*.*/, "") }.join
            ["Integers", ("Sequences" if written.match?(/\bLen\(/)), "TLC", (Tools::PINKYS if written.match?(/\b(?:Blank|NotFollowed)\(/))].compact
          end

          def borrowed = @scope.used.each_value.flat_map(&:borrowed)

          def any_id(sets)
            return [] unless @scope.plain?

            ["AnyId == #{sets.join(" \\cup ")}", *of_type(Id, "AnyId"), *borrowed.select { |one| one.type == "AnyId" }.map { |one| "ASSUME #{one.name} \\subseteq AnyId" }]
          end

          # What can be asked of each constant of this type: every value of it (RFC 0016, "The numbers allowed, compared and tried").
          def of_type(type, set)
            @scope.constants.select { |constant| constant.field.type == type }.map { |constant| "ASSUME #{constant.name} \\subseteq #{set}" }
          end

          def header
            gaps = @scope.gaps.map { |gap| "  #{gap}" }
            gaps = ["", "NOT FOLLOWED. Each of these is a NotFollowed below, and allows more than the code does. Write it by hand:", *gaps] if gaps.any?
            remarks = @scope.remarks.any? ? ["", *@scope.remarks] : Array.new
            remarks = ["", *@notes, *remarks] if @notes.any?
            lines = ["Written by pnk export tla from the code of #{@slice.aggregate}, once. It says what the code does, mistakes",
                     "included, and not what is needed: that goes in #{@name}Requirements.tla. Change this file by hand from here.", *gaps, *remarks]
            lines.flat_map { |line| line.empty? ? ["\\*"] : Formula.comment(line) }
          end

          # TLA+ writes a field after a dot, and a status in quotes.
          def check_names
            @scope.kinds.each_key { |kind| [*kind.fields.map(&:name), kind.machine&.name].compact.each { |name| Names.check(name.name) } }
          end
        end
      end
    end
  end
end
