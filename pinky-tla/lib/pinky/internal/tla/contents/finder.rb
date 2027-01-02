# frozen_string_literal: true

require_relative "../connection/expansion"

module Pinky
  module Internal
    module TLA
      class Contents
        # Finds what each definition of a spec is for.
        class Finder
          # The definitions that every spec has, by the names that RFC 0016 gives them.
          FIXED = { "Init" => :start, "Next" => :next, "Operations" => :operations, "Environment" => :environment }.freeze
          FAIRNESS = %i[weak_fairness strong_fairness].freeze
          # What a rule may claim of every run (RFC 0030). [][A]_v is a claim too.
          CLAIMS = %i[eventually infinitely_often eventually_always leads_to].freeze
          # What makes a formula about more than one state.
          NOT_STATE = [:primed, :unchanged, :always, *CLAIMS, *FAIRNESS].freeze
          RULES = %i[rule step_rule run_rule].freeze
          # What a comparison with the code has to answer for. The others are looked at with what uses them.
          COMPARED = [*RULES, :postcondition, :action, :start, :operations, :environment, :records].freeze
          NOT_YET = "it isn't compared with the code yet"
          private_constant :FIXED, :FAIRNESS, :CLAIMS, :NOT_STATE, :RULES, :COMPARED, :NOT_YET

          def initialize(spec, connected: false)
            @spec = spec
            refuse_requirements_left_out
            @text = Text.new(spec)
            refuse_other_specs unless connected
            @fixed = Hash.new.compare_by_identity
            FIXED.each { |name, use| @fixed[fixed(name)] = use }
            @fairness = [] #: Array[Spec::Expression] # escape: Steep has to be told what an empty list is for.
          end

          # Each WF_v(…) and SF_v(…) that Spec assumes, with the \A right around it, once `items` has run.
          attr_reader :fairness

          def items
            check_spec
            refuse_actions_in_requirements
            own = @text.definitions.map { |one| others.key?(@text.unit(one)) ? [] : own_uses(one) }
            check_rules(own)
            ruled = reached(@text.definitions.zip(own).filter_map { |one, uses| one if uses&.intersect?([*RULES, :postcondition, :start]) })
            assumed = set(@text.reach(@text.modules.flat_map { |unit| unit.assumptions.flat_map { |one| @text.called(one.body, unit) } }))

            @text.definitions.each_with_index.map do |one, at|
              place = others[@text.unit(one)]
              next other(one, place) if place
              uses = own.fetch(at)
              uses << :of_rule if ruled.key?(one)
              uses << :of_assumption if assumed.key?(one)
              uses << :value if uses.empty? && one.parameters.empty? && @text.truth?(one) == false
              item(one, uses)
            end + marked_apart
          end

          private

          # No definition has what is written in an ASSUME itself, or after WITH.
          def marked_apart
            @text.modules.flat_map do |unit|
              assumed = unit.assumptions.map { |one| marked(unit, one.name || "ASSUME", one.line, :assumption, [one.body]) }
              given = unit.instances.map { |one| marked(unit, one.name || one.of, one.line, :given, one.with.values) }
              [*assumed, *given].compact
            end
          end

          def marked(unit, name, line, use, expressions)
            marks = expressions.flat_map { |one| @text.marks_in(one, unit) }.uniq
            Item.new(unit: unit.name, name:, line:, meaning: "", uses: [use].freeze, marks: marks.freeze, reason: unwritten(marks)) if marks.any?
          end

          def set(definitions)
            # escape: an empty hash doesn't say what it will hold.
            found = Hash.new.compare_by_identity #: Hash[Spec::Definition, bool]
            definitions.each { |one| found[one] = true }
            found
          end

          # What a call that a branch makes uses, directly or not.
          def called = @called ||= reached(%w[Operations Environment].map { |name| fixed(name) })

          # What these call, directly or not. One that no other of them calls isn't in it.
          def reached(definitions) = set(@text.reach(definitions.flat_map { |one| @text.calls(one) }))

          def fixed(name)
            @text.find(@spec.root, name) or raise NoAnswer.new("#{@spec.name}.tla has no #{name}, so Pinky can't tell its actions from its rules.",
                                                               "write one, as pnk export tla does.")
          end

          def refuse(unit, line, problem, next_step) = raise(NoAnswer.new("#{unit.name}.tla:#{line}: #{problem}.", next_step))

          def requirements = "#{@spec.name}Requirements"

          # Nothing would say that the rules there aren't read.
          def refuse_requirements_left_out
            name = @spec.left_out.first or return
            raise NoAnswer.new("#{name}.tla doesn't use #{name}Requirements.tla, which is beside it, so nothing reads the rules there.", "write INSTANCE #{name}Requirements in #{name}.tla, after its variables.")
          end

          # Connection doesn't follow what the requirements use, so nothing would say how they connect to another module's spec.
          def refuse_other_specs
            @text.modules.reject { |unit| @text.own?(unit) || others.key?(unit) }.each do |unit|
              other = unit.instances.find { |one| one.of != requirements } or next
              refuse(unit, other.line, "it uses #{other.of}, and Pinky can't compare requirements that use another module's spec with the code yet",
                     "use #{other.of} in #{@spec.name}.tla instead, and name there what the requirements need of it.")
            end
          end

          # The modules of the specs that this one uses, directly or not, and their requirements, each with where it is read: their names can
          # stand for something else there. Each of those specs is compared with the code by itself.
          def others
            @others ||= begin
              whole = @whole = Connection::Expansion.new(@spec)
              # escape: an empty hash doesn't say what it will hold.
              found = Hash.new.compare_by_identity #: Hash[Spec::Unit, Connection::Expansion::Place]
              places = @text.modules.select { |unit| @text.own?(unit) }.map { |unit| whole.root.with(unit:) }
              places.each do |place|
                used = place.unit.instances.select { |one| @spec.modules.key?(one.of) && !(one.of == requirements && @text.own?(place.unit)) }
                inner = used.map { |one| whole.inside(one, place) }
                inner += place.unit.extends.filter_map { |name| @spec.modules[name] }.map { |unit| place.with(unit:) } unless @text.own?(place.unit)
                inner.reject { |one| @text.own?(one.unit) || found.key?(one.unit) }.each do |one|
                  found[one.unit] = one
                  places << one
                end
              end
              found
            end
          end

          # A definition of another module's spec. What it reads that this spec gives as empty isn't checked here: TLC takes it for an empty
          # system, in which every rule about it holds (RFC 0016, "Flows"). Connection has refused every branch and every rule here that needs it.
          def other(definition, place)
            whole = @whole or raise ArgumentError, "others first"
            # What a module that the other spec EXTENDS says isn't read here: only an INSTANCE says what its names stand for.
            # A value, such as a set of ids, is looked at with what uses it.
            value = definition.parameters.empty? && @text.truth?(definition) == false
            read = place.instance&.of == place.unit.name && !FIXED.key?(definition.name) && definition.name != "Spec" && shape(definition).empty? && !value
            missing = read ? whole.missing(whole.of(definition.body, place.with(names: definition.parameters.to_h { |name| [name, whole.number(:taken, name)] }))) : Array.new
            reason = "it reads #{missing.join(", ")}, which #{@spec.name}.tla gives as empty, so #{@spec.name}.tla doesn't check it" if missing.any?
            Item.new(unit: place.unit.name, name: definition.name, line: definition.line, meaning: definition.comment, uses: [:other].freeze, marks: Array.new.freeze, reason:)
          end

          # They say what must be true, and never how (RFC 0016, "Three layers").
          def refuse_actions_in_requirements
            unit = @spec.modules[requirements] or return
            in_steps = set(@text.reach(@text.definitions.flat_map { |one| @text.called_in_steps(one) }))
            # Spec says Next of every step, so what a step of the spec does is looked at first.
            steps = set(@text.reach(%w[Next Operations Environment].map { |name| fixed(name) }))
            action = @text.definitions.find { |one| @text.unit(one).equal?(unit) && @text.effect?(one) && (steps.key?(one) || !in_steps.key?(one)) } or return
            refuse(unit, action.line, "#{action.name} says what happens to a variable, and the requirements never say how",
                   "move it to #{@spec.name}.tla, or write a rule about each step, with [][…]_v.")
          end

          # Any other Spec hides mistakes: Pinky compares Next, and TLC would play something else (RFC 0016, "Checking a spec").
          def check_spec
            found = @text.find(@spec.root, "Spec") or return
            unit = @text.unit(found)
            start, steps, *fair = conditions(found.body)
            right = start && steps && found.parameters.empty? && calls?(start, unit, "Init") && steps.form == :always && calls?(steps.parts.fetch(0), unit, "Next") &&
                    listed(steps.parts.fetch(1), unit) == @text.modules.flat_map { |one| one.variables.keys }.uniq.sort && fair.all? { |one| fairness?(one, unit) }
            refuse(unit, found.line, "Spec isn't Init /\\ [][Next]_vars, with all the variables in vars, and then only fairness", "write it so.") unless right

            found = fair.flat_map { |one| fairness_of(one, unit) || [] }
            found.each { |node, place| check_step(node, place) }
            @fairness = fair.flat_map { |one| written_fairness(one, unit) }
          end

          # Each WF_v(…) and SF_v(…) of fairness, with the \A right around it, as the spec writes it.
          def written_fairness(expression, unit)
            return [expression] if FAIRNESS.include?(expression.form)

            if expression.form == :all
              inner = written_fairness(expression.parts.fetch(1), unit)
              return inner == [expression.parts.fetch(1)] ? [expression] : inner
            end
            return expression.parts.flat_map { |one| written_fairness(one, unit) } if and?(expression)

            called = called_by(expression, unit)
            called ? written_fairness(called.body, @text.unit(called)) : []
          end

          # Fairness on a step that Next doesn't have drops the runs where that step stays possible, and those can be the ones that break a
          # rule (RFC 0030, "Fairness").
          def check_step(fairness, unit)
            action = fairness.parts.fetch(1)
            return if step_of_next?(action, unit)

            given = given_next(action, unit)
            refuse(unit, fairness.line, "the fairness is about a step that Next may not have, so a false \"eventually\" could hold",
                   given ? "write Next in the body of #{given}, as in #{given}(…) == … /\\ Next: a parameter that stands for Next isn't its name." \
                         : "write the step with /\\ Next, as in WF_vars(… /\\ Next), or use Next, Operations or Environment alone.")
          end

          # The definition that the action gives Next, Operations or Environment to, as Fair_with in Fair_with(id, Next), or nil.
          def given_next(action, unit)
            return action.parts.lazy.filter_map { |one| given_next(one, unit) }.first if and?(action)

            called = called_by(action, unit) or return
            return called.name if action.parts.any? { |one| %w[Next Operations Environment].any? { |name| calls?(one, unit, name) } }

            given_next(called.body, @text.unit(called))
          end

          # Next, Operations or Environment of this spec by its name, or a conjunction with one of them as a part, directly or through a
          # definition. A parameter that stands for one isn't its name.
          def step_of_next?(action, unit)
            return action.parts.any? { |one| step_of_next?(one, unit) } if and?(action)

            called = called_by(action, unit) or return false
            return true if %w[Next Operations Environment].any? { |name| called.equal?(@text.find(@spec.root, name)) }

            step_of_next?(called.body, @text.unit(called))
          end

          # A rule about a run assumes nothing of it: it is made of claims, with only /\ and \A around them (RFC 0030). Fairness stands in Spec
          # alone, where every rule assumes it.
          def check_rules(own)
            spec = @text.find(@spec.root, "Spec")
            of_spec = set(spec ? @text.reach([spec]) : [])
            @text.definitions.zip(own).each do |one, uses|
              next if uses.nil? || uses.include?(:spec) || !uses.intersect?(%i[run_rule step_rule])
              scope = Scope.new(unit: @text.unit(one), given: {}, locals: {})
              next if claims?(one.body, scope)
              break if fairness?(one.body, @text.unit(one))

              inner = inner_claim(one.body, scope)
              refuse(@text.unit(one), one.line, "#{one.name} assumes something of the run, so it could hold with nothing checked",
                     if inner
                       "write out the formula of #{inner} in #{one.name}, so that no claim stands inside another: <>(<>P) says the same as <>P."
                     else
                       "write it as claims, such as <>(…) or P ~> Q, with only /\\ and \\A around them. Fairness in Spec is assumed by every rule: " \
                         "add only the weakest one the app gives, on the one step it needs."
                     end)
            end
            apart = @text.definitions.find { |one| !others.key?(@text.unit(one)) && !of_spec.key?(one) && @text.nodes(one).any? { |node| FAIRNESS.include?(node.form) } }
            return unless apart

            refuse(@text.unit(apart), apart.line, "#{apart.name} has fairness outside Spec, and fairness stands in Spec only",
                   "move it to Spec, only if the app gives that step its turn, on the one step that a rule needs, with /\\ Next. Every rule assumes it there.")
          end

          # Where an expression of a rule is read: its module, what each parameter stands for, and the definitions of the LETs around it.
          Scope = Data.define(:unit, :given, :locals)
          # What a parameter stands for, in the place of the call.
          Given = Data.define(:expression, :scope)
          private_constant :Scope, :Given

          # A definition that is a claim, where a claim needs a formula about one state, as Hidden in <>Hidden with Hidden == <>P, or nil.
          def inner_claim(expression, scope)
            expression.parts.each { |part| inner_claim(part, scope)&.then { |inner| return inner } }
            return unless CLAIMS.include?(expression.form)

            expression.parts.find { |part| part.form == :call && !state?(part, scope) && claims?(part, scope) }&.value&.to_s
          end

          # A formula about one state claims it of the first state, and assumes nothing either.
          def claims?(expression, scope)
            return true if state?(expression, scope)

            parts = expression.parts
            return parts.all? { |one| state?(one, scope) } if CLAIMS.include?(expression.form)

            case expression.form
            when :operator then and?(expression) && parts.all? { |one| claims?(one, scope) }
            when :all then state?(parts.fetch(0), scope) && claims?(parts.fetch(1), bound(expression, scope))
            when :let then claims?(parts.fetch(0), inside_let(expression, scope))
            when :call then followed(expression, scope) { |body, inner| claims?(body, inner) }
            when :parameter then scope.given[expression.value.to_s]&.then { |given| claims?(given.expression, given.scope) } || false
            when :always then true
            else false
            end
          end

          # About one state: no ', no UNCHANGED and no temporal operator, in it or in what it calls.
          def state?(expression, scope)
            return false if NOT_STATE.include?(expression.form)

            case expression.form
            when :let then state?(expression.parts.fetch(0), inside_let(expression, scope))
            when :call then expression.parts.all? { |one| state?(one, scope) } && followed(expression, scope) { |body, inner| state?(body, inner) }
            when :parameter then scope.given[expression.value.to_s]&.then { |given| state?(given.expression, given.scope) } != false
            when :all, :exists, :function then expression.parts.all? { |one| state?(one, bound(expression, scope)) }
            else expression.parts.all? { |one| state?(one, scope) }
            end
          end

          def bound(expression, scope) = scope.with(given: scope.given.except(expression.value.to_s))
          def inside_let(expression, scope) = scope.with(locals: scope.locals.merge(expression.definitions.to_h { |one| [one.name, one] }))

          # The body of the definition that a call means, with its arguments in place of its parameters.
          def followed(call, scope)
            name = call.value.to_s
            local = scope.locals[name]
            definition = local || @text.find(scope.unit, name) or return false
            given = definition.parameters.each_with_index.to_h { |parameter, at| [parameter, Given.new(expression: call.parts.fetch(at), scope:)] }
            yield definition.body, local ? scope.with(given: scope.given.merge(given)) : Scope.new(unit: @text.unit(definition), given:, locals: {})
          end

          def conditions(body) = and?(body) ? body.parts.flat_map { |part| conditions(part) } : [body]
          def and?(body) = body.form == :operator && body.value == "/\\"
          def calls?(expression, unit, name) = called_by(expression, unit).then { |one| one ? one.equal?(@text.find(@spec.root, name)) : false }

          # The definition that an expression of this module calls, or nil. Another module can have one of that name too.
          def called_by(expression, unit) = (@text.find(unit, expression.value.to_s) if expression.form == :call)

          # The names of the variables in <<x, y>>, in x, or in a definition of either. The requirements can be given other variables under these
          # names, so a list from there is none.
          def listed(expression, unit)
            return [expression.value.to_s] if expression.form == :variable
            return expression.parts.map { |one| one.value.to_s }.sort if expression.form == :tuple

            called = called_by(expression, unit)
            called && @text.shares?(unit, expression.value.to_s) && @text.own?(@text.unit(called)) ? listed(called.body, @text.unit(called)) : []
          end

          def fairness?(expression, unit) = !fairness_of(expression, unit).nil?

          # Each WF_v(…) and SF_v(…) of an expression that is only fairness, with its module, or nil.
          def fairness_of(expression, unit)
            return [[expression, unit]] if FAIRNESS.include?(expression.form)
            return fairness_of(expression.parts.fetch(1), unit) if expression.form == :all
            return expression.parts.map { |one| fairness_of(one, unit) }.then { |all| all.all? ? all.flatten(1) : nil } if and?(expression)

            called = called_by(expression, unit)
            called ? fairness_of(called.body, @text.unit(called)) : nil
          end

          # What it is for by itself and as what a branch calls. A rule stays one when a guard asks it too.
          def own_uses(definition)
            fixed = @fixed[definition] and return [fixed]
            return [:spec] if of_spec?(definition)

            effect = @text.effect?(definition)
            uses = [*((effect ? :action : :part) if called.key?(definition)), *shape(definition)]
            uses << rule(definition) if uses.none?(:bound) && definition.parameters.empty? && !effect && @text.truth?(definition)
            uses << :postcondition if definition.name.end_with?("_ensures") && definition.parameters.any? && !effect && @text.truth?(definition) != false
            uses
          end

          # Spec, and what it says of fairness, which TLC takes for granted. The requirements can't name Next, so none of it is there.
          def of_spec?(definition)
            spec = @text.find(@spec.root, "Spec") or return false
            definition.equal?(spec) || (@text.reach([spec]).any? { |one| one.equal?(definition) } && fairness?(definition.body, @text.unit(definition)))
          end

          def shape(definition)
            # Wherever the set is: in a LET, in an IF, in a NotCompared, or for a parameter.
            return [:records] if @text.truth?(definition) != true && @text.nodes(definition).any? { |node| node.form == :record_set }
            return [] if definition.parameters.any?
            return [:bound] if bound?(definition.body)
            return [] unless list?(definition)

            [definition.equal?(@text.find(@spec.root, "Outside")) ? :outside : :variables]
          end

          # <<x, y>>, or one variable where TLA+ takes a list of them. Anywhere else, one by itself could be true or false.
          def list?(definition)
            return definition.body.parts.any? if definition.body.form == :tuple
            return false unless definition.body.form == :variable

            definition.equal?(@text.find(@spec.root, "Outside")) || @text.definitions.any? do |one|
              places = @text.nodes(one).filter_map do |node|
                next node.parts.fetch(1) if node.form == :always

                node.parts.fetch(0) if [:unchanged, *FAIRNESS].include?(node.form)
              end
              places.any? { |place| place.form == :call && @text.find(@text.unit(one), place.value.to_s).equal?(definition) }
            end
          end

          def bound?(body)
            level, most = body.parts
            body.form == :operator && body.value == "<=" && level&.value == "TLCGet" && most&.form == :number
          end

          def rule(definition)
            forms = @text.reach([definition]).flat_map { |one| @text.nodes(one) }.map(&:form)
            return :run_rule if forms.intersect?([*CLAIMS, *FAIRNESS])

            forms.include?(:always) ? :step_rule : :rule
          end

          def item(definition, uses)
            marks = @text.marks(definition)
            Item.new(unit: @text.unit(definition).name, name: definition.name, line: definition.line, meaning: definition.comment,
                     uses: uses.freeze, marks: marks.freeze, reason: reason(definition, uses, marks))
          end

          def reason(definition, uses, marks)
            said = [(unknown(definition) if uses.empty? || unclear?(definition, uses) || stray?(definition, uses)), unwritten(marks)].compact.join("; ")
            said = kept_open(uses) if said.empty?
            uses.intersect?(RULES) && uses.include?(:part) ? "#{said}. An action uses it too" : said
          end

          def unwritten(marks)
            left = marks.select { |mark| mark.word == "NotFollowed" }
            "a person still has to write #{left.join(", ")}" if left.any?
          end

          # Why it is open although Pinky can tell what it is for, and all of it is written.
          def kept_open(uses)
            return "only TLC checks it, since it is about a whole run" if uses.include?(:run_rule)
            return "Pinky can't compare what is outside the app" if uses.include?(:outside)

            NOT_YET if uses.intersect?(COMPARED)
          end

          # It could be a rule, also when something uses it.
          def unclear?(definition, uses)
            definition.parameters.empty? && !uses.intersect?(%i[action variables outside]) && @text.truth?(definition).nil?
          end

          # It says what happens to a variable, as an action does, and only a rule names it. What a rule says of each step can compare the
          # two states, as in pass' <= pass, or read the next one, as in pass'[1].rides = 9, and is looked at with the rule.
          def stray?(definition, uses) = !uses.intersect?(%i[action spec]) && !@fixed.key?(definition) && @text.changes?(definition)

          def unknown(definition)
            why = if @text.effect?(definition) then "it says what happens to a variable, and no branch of Operations or Environment calls it"
                  elsif definition.parameters.any? then "it takes #{definition.parameters.join(", ")}, and no action and no rule uses it. A flow that this spec doesn't have may use it"
                  else "it may be true or false, and nothing in it says which"
                  end
            "Pinky can't tell what it is for: #{why}"
          end
        end
      end
    end
  end
end
