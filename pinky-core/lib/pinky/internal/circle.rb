# frozen_string_literal: true

module Pinky
  module Internal
    # Modules that use each other, directly or through other modules (RFC 0036). Module A uses module B when a flow of A has
    # a part that is an operation of B: a flow's part is the only place where a Pinky declaration names another module
    # (RFC 0004). Pinky refuses a circle, so that each module can be built, checked and written as a spec after those that
    # it uses.
    class Circle
      # A flow of the circle that has parts of its other modules, and the file and line of the first part that names one.
      Closing = Data.define(:flow, :parts, :line)

      # Raises ArgumentError for the first circle among the modules of `flows`, or only for the one that `around` is in.
      # `folder` is left out of the paths that the message names.
      def self.check(flows, folder, around: nil)
        circle = new(flows).first(around) or return

        circle.refuse(folder)
      end

      # Every flow that a module defines, private ones too.
      def self.flows_of(modules)
        found = modules.flat_map do |mod|
          # escape: only a private method of the module knows its private constants.
          names = mod.__send__(:_inside) #: Array[Symbol]
          names.select { |name| mod.const_defined?(name, false) && !mod.autoload?(name, false) }.map { |name| mod.const_get(name, false) }
        end
        # escape: Steep doesn't narrow a class by the class it inherits from.
        _ = found.grep(Class).select { |one| one < Flow }.uniq
      end

      # The flows that a constant leads to, whatever defined them. A class that a test took out of its module is left out.
      def self.named_flows
        found = Flow.subclasses.select do |flow|
          name = flow.name
          name && !name.include?("#") && Object.const_defined?(name) && Object.const_get(name).equal?(flow)
        end
        # escape: Ruby's own signatures give the subclasses of any class as Class.
        _ = found
      end

      def self.home(named) = named.name.to_s.rpartition("::").first

      def initialize(flows, modules = nil)
        @flows = flows.sort_by(&:to_s)
        @modules = modules
        @uses = Hash.new { |uses, home| uses[home] = [] }
        @flows.each do |flow|
          from = Circle.home(flow)
          flow.parts.each do |part|
            to = Circle.home(part.operation)
            @uses[from] << to unless to == from || !pinky_module?(to) || @uses[from].include?(to)
          end
        end
      end

      # The circle that comes first by the names of its modules, as a Circle of those modules alone. Only the one that `around` is in, when it
      # is given.
      def first(around = nil)
        homes = around ? [Circle.home(around)] : @uses.keys.sort
        found = homes.lazy.map { |home| circle_of(home) }.find { |modules| modules.size > 1 }
        Circle.new(@flows, found) if found
      end

      def refuse(folder)
        modules = @modules || []
        closing = closing(modules)
        lines = closing.map do |one|
          homes = one.parts.map { |operation| Circle.home(operation) }.uniq
          place = one.line.to_s.delete_prefix("#{folder}/")
          "  #{one.flow} (#{place}) has #{one.parts.size > 1 ? "parts" : "a part"} of #{Circle.listed(homes)}: #{Circle.listed(one.parts.map(&:to_s))}."
        end
        raise ArgumentError, ["#{Circle.listed(modules)} use each other: a flow of each one has a part of another one. Pinky refuses that.",
                              *lines, "Next: #{next_step(modules, closing)}"].join("\n")
      end

      # "A and B", "A, B and C".
      def self.listed(names) = names.size > 1 ? "#{names[0...-1].to_a.join(", ")} and #{names.last}" : names.first.to_s

      private

      def pinky_module?(name) = !name.empty? && Object.const_defined?(name) && Object.const_get(name).is_a?(Pinky::BoundedContext)

      # The modules that reach `home` and that it reaches, with it, in the order of their names.
      def circle_of(home)
        reached(home).select { |other| reached(other).include?(home) }.then { |others| [home, *others].uniq.sort }
      end

      # The modules that one uses, directly or not.
      def reached(start)
        found = [start]
        found.each { |home| found.concat(@uses[home] - found) }
        found.drop(1)
      end

      # Each flow of the circle that has a part of another of its modules.
      def closing(modules)
        @flows.filter_map do |flow|
          home = Circle.home(flow)
          next unless modules.include?(home)

          # escape: only a private method of the flow knows where its parts are declared.
          lines = flow.__send__(:_part_lines) #: Array[String?]
          found = flow.parts.each_with_index.select { |part, _| (modules - [home]).include?(Circle.home(part.operation)) }
          next if found.empty?

          Closing.new(flow:, parts: found.map { |part, _| part.operation }.uniq, line: lines[found.first&.last.to_i])
        end
      end

      # Rule 4: the module that can take every flow that closes the circle, since each of them has a part of it. The fewest to move, then
      # by name.
      def next_step(modules, closing)
        takes = modules.filter_map do |home|
          moved = closing.reject { |one| Circle.home(one.flow) == home }
          # escape: Steep takes a pair for an Array of either.
          pair = [home, moved] #: [String, Array[Closing]]
          pair if moved.all? { |one| one.parts.any? { |operation| Circle.home(operation) == home } }
        end
        home, moved = takes.min_by { |each_home, each_moved| [each_moved.size, each_home] }
        unless home && moved
          return "no module of these has a part in every one of these flows, so moving them into one doesn't end it. " \
                 "Take a part of another module out of one flow, and give it only the record's id as input. " \
                 "Or put these flows into a new module, with an aggregate that each of them changes. Then run this again."
        end

        expose = moved.flat_map { |one| unexposed(one.flow) }.uniq
        "move #{Circle.listed(moved.map { |one| one.flow.to_s })} into #{home}, so that #{home} uses the others and none of them uses #{home}. " \
          "#{"Expose #{Circle.listed(expose)} to flows. " if expose.any?}Then run this again."
      end

      # The operations of a flow's own module that it would take with it, and that aren't exposed to flows yet.
      def unexposed(flow)
        home = Object.const_get(Circle.home(flow))
        flow.parts.map(&:operation).select do |operation|
          Circle.home(operation) == Circle.home(flow) && !home.exposes(to: :flows).include?(Names.snake(operation.name.to_s.split("::").last.to_s))
        end.map(&:to_s)
      end
    end
  end
end
