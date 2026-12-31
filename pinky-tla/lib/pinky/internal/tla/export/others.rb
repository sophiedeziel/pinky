# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      class Export
        # The other modules whose specs the spec of a slice would use, and what keeps it from connecting to them. It is read from
        # the declarations: no spec has to be there, and no Java.
        class Others
          # `modules` has to be every module of the app.
          def initialize(slice, modules)
            @slice = slice
            @modules = modules
            @home = Others.home(slice.aggregate)
            @flows = modules.flat_map do |mod|
              # escape: only a private method of the module knows its private constants.
              found = mod.__send__(:_inside).select { |name| mod.const_defined?(name, false) }.map { |name| mod.const_get(name, false) }
              found.select { |one| one.is_a?(Class) && one < Pinky::Flow }
            end.uniq.sort_by(&:to_s)
          end

          # The modules whose records this module's own flows touch, by name.
          def names = @slice.outside.select(&:held).map { |one| Others.home(one.aggregate) }.uniq.sort

          # Why Pinky can't work out yet how this spec connects to the others, as a sentence without its end, or nil when it can (#186).
          # `there` are the modules that have a spec. A spec that this one uses can be what is in the way, with those that it uses itself.
          def obstacle(there)
            homes = [@home]
            homes.each { |home| homes.concat((used(home) & there) - homes) }
            homes.lazy.filter_map { |home| in_the_way(home, used(home) & there) }.first
          end

          # The slice for a spec that uses those of `there`: with its own flows, and each other flow that changes its records and that no spec
          # which it uses has whole. Such a flow is written here, from its parts (RFC 0016, "Flows").
          def connected(there)
            kinds = @slice.outside.select(&:held).map(&:aggregate).select { |kind| there.include?(Others.home(kind)) }
            found = (@slice.flows + kinds.flat_map { |kind| Slice.of(kind, @modules).flows }).uniq(&:flow).reject { |one| Others.home(one.flow) == @home }
            changing = found.select { |one| one.callable && changes?(one.flow, @home, there) }
            here = changing.reject { |one| there.include?(Others.home(one.flow)) && whole?(@home, one.flow) }
            @slice.with(flows: @slice.flows.select(&:own) + here.map { |one| one.with(own: false) })
          end

          # The flows of this module that touch nothing of its own. No spec has one whole.
          def nowhere = @flows.select { |flow| Others.home(flow) == @home && Others.away?(flow) }

          # A module's name as a spec writes it.
          def self.written(name) = name.gsub("::", "_")

          def self.home(named) = named.name.to_s.rpartition("::").first
          def self.touched(flow) = flow.parts.map { |part| part.operation.aggregate }.uniq

          # Whether a flow touches nothing of its own module.
          def self.away?(flow) = touched(flow).none? { |kind| home(kind) == home(flow) }

          private

          # What else changes the records of a module without a spec is one action, Neighbours_change, so no flow is in the way there.
          def in_the_way(home, specs)
            return if specs.empty?

            circle = circle(home)
            return "#{circle.join(" uses ")}, and two specs can't use each other" if circle

            spec = home == @home ? "this spec" : "the spec of #{home}"
            away = @flows.find { |flow| Others.home(flow) == home && Others.away?(flow) && changes?(flow, home, specs) }
            "#{away} changes records that #{spec} has, and touches nothing of its own module, so no spec has it whole" if away
          end

          # Whether a flow changes records that the spec of a module has, of its own or of one of these specs.
          def changes?(flow, home, specs)
            flow.parts.map(&:operation).any? { |one| one.verb != :reads && holds?(home, one.aggregate) && [home, *specs].include?(Others.home(one.aggregate)) }
          end

          def whole?(home, flow) = Others.touched(flow).all? { |kind| holds?(home, kind) }

          # Whether the spec of a module has these records: its own, and those that its own flows touch.
          def holds?(home, kind)
            return @slice.holds?(kind) if home == @home

            Others.home(kind) == home || @flows.any? { |flow| Others.home(flow) == home && Others.touched(flow).include?(kind) }
          end

          # The modules that `home` uses through its own flows.
          def used(home) = @flows.select { |flow| Others.home(flow) == home }.flat_map { |flow| Others.touched(flow) }.map { |kind| Others.home(kind) }.uniq.sort - [home]

          # The shortest way from a module back to itself, or nil.
          def circle(start)
            ways = [[start]]
            # escape: Steep has to be told what an empty list is for.
            seen = [] #: Array[String]
            ways.each do |way|
              used(way.fetch(-1)).each do |home|
                return [*way, home] if home == start
                next if seen.include?(home)

                seen << home
                ways << [*way, home]
              end
            end
            nil
          end
        end
      end
    end
  end
end
