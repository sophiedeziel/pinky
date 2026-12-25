# frozen_string_literal: true

require "psych"

module Pinky
  module Internal
    module CLI
      # The app's settings file, `pinky.yml`, beside `app.rb`: how far Pinky searches the app and single modules (RFC
      # 0012). It is optional, and so is every line in it. Only pnk reads it, as plain values: nothing in it is run. A
      # mistake in it raises Failure, so that it never reads as the defaults.
      class Settings
        FILE = "pinky.yml"

        # The bounds an app can set. Each is a whole number, at least 1.
        BOUNDS = %w[steps per_kind states].freeze

        # One search to run: `modules` get the level of their rules from it, and are searched `together` with every
        # module that flows link them to, under `bounds`.
        Planned = Data.define(:modules, :together, :bounds)

        # Reads the settings file of `folder` for an app that has `modules`. Without the file, every bound is Pinky's.
        def self.read(folder, modules)
          file = File.join(folder, FILE)
          new(File.file?(file) ? File.read(file) : "", modules)
        end

        def initialize(text, modules)
          @modules = modules
          @app = no_bounds
          @single = {}
          document = parse(text)
          read_top(document) if document
        end

        # The bounds that `mod` is searched with. Each one is looked up on its own: the module's, else the app's, else
        # Pinky's.
        def bounds(mod) = Search::BOUNDS.with(**@app, **@single.fetch(mod.name.to_s, no_bounds))

        # The searches to run, in the order of the modules. Linked modules with the same bounds share one search, so an
        # app that sets nothing for single modules pays once per linked group.
        def searches
          Search.linked(@modules).flat_map do |together|
            together.group_by { |mod| bounds(mod) }.map { |bounds, modules| Planned.new(modules:, together:, bounds:) }
          end
        end

        private

        def no_bounds = {}

        # The file's one document, or nil for a file with nothing but comments.
        def parse(text)
          documents = Psych.parse_stream(text, filename: FILE).children
          wrong nil, "it holds #{documents.size} documents", "keep one, and remove the lines of ---." if documents.size > 1

          documents.first&.children&.first
        rescue Psych::SyntaxError => e
          raise Failure.new("#{FILE} can't be read as YAML: #{e.problem} #{e.context}, at line #{e.line}.".squeeze(" "),
                            "correct that line, then run this again.")
        end

        def read_top(document)
          entries(document, "the file", "search: and the bounds under it").each do |key, value|
            unknown(key, %w[search], "the file") unless key.value == "search"
            read_search(value)
          end
        end

        def read_search(search)
          entries(search, "search:", "the bounds, such as states: 300_000").each do |key, value|
            next @app[key.value.to_sym] = bound(key, value) if BOUNDS.include?(key.value)

            unknown(key, [*BOUNDS, "modules"], "search:") unless key.value == "modules"
            read_modules(value)
          end
        end

        def read_modules(modules)
          names = @modules.map { |mod| mod.name.to_s }
          entries(modules, "modules:", "a module's name, and its bounds under it").each do |key, value|
            name = key.value
            unless names.include?(name)
              meant = Names.closest(name, names.map(&:to_sym))
              wrong key, "the app has no module #{name}#{". Did you mean #{meant}?" if meant}",
                    "write a module's full Ruby name#{": the app has #{names.join(", ")}" if names.any?}."
            end

            set = @single[name] = no_bounds
            entries(value, "#{name}:", "the bounds, such as steps: 6").each do |bound, number|
              unknown(bound, BOUNDS, "#{name}:") unless BOUNDS.include?(bound.value)
              set[bound.value.to_sym] = bound(bound, number)
            end
          end
        end

        # The keys of a mapping, each with its value. A key written twice is refused: Ruby's YAML would keep the last one
        # and say nothing.
        # A key with nothing under it sets nothing, as when every line under it is commented out.
        def entries(node, place, holds)
          return [] if node.is_a?(Psych::Nodes::Scalar) && node.plain && node.value.empty?

          unless node.is_a?(Psych::Nodes::Mapping)
            wrong node, "#{place} holds #{written(node)}, and no keys", "write #{holds}, or remove the line."
          end
          wrong node, "#{place} uses an anchor or a tag", "write plain keys and numbers." if node.anchor || node.tag

          seen = Hash.new
          node.children.each_slice(2).map do |key, value|
            unless key.is_a?(Psych::Nodes::Scalar) && key.plain && key.tag.nil? && key.anchor.nil?
              wrong key, "a key under #{place} isn't a plain name", "write the key without quotes, tags or anchors."
            end
            first = seen[key.value]
            wrong key, "#{key.value}: is written twice under #{place}, also at line #{first}", "keep one of them." if first

            seen[key.value] = line(key)
            # A mapping's children come in pairs.
            [key, value || key]
          end
        end

        def bound(key, node)
          plain = node.is_a?(Psych::Nodes::Scalar) && node.plain && node.tag.nil? && node.anchor.nil?
          return node.value.delete("_").to_i if plain && node.is_a?(Psych::Nodes::Scalar) && node.value.match?(/\A[1-9](_?\d)*\z/)

          wrong node, "#{key.value}: is #{written(node)}, and a bound is a whole number, at least 1",
                "write a number such as #{key.value}: #{Search::BOUNDS.to_h.fetch(key.value.to_sym)}."
        end

        def unknown(key, known, place)
          meant = Names.closest(key.value, known.map(&:to_sym))
          wrong key, "Pinky knows no key #{key.value}: under #{place}#{". Did you mean #{meant}:?" if meant}",
                "write one of #{known.map { |name| "#{name}:" }.join(", ")}, or remove the line."
        end

        def written(node)
          case node
          when Psych::Nodes::Scalar then node.value.empty? ? "nothing" : node.value.inspect
          when Psych::Nodes::Sequence then "a list"
          when Psych::Nodes::Mapping then "keys of its own"
          else "an alias"
          end
        end

        # Psych counts lines from 0.
        def line(node) = node.start_line.to_i + 1

        def wrong(node, problem, next_step)
          raise Failure.new("#{FILE}#{", line #{line(node)}" if node}: #{problem}#{"." unless problem.end_with?("?")}", next_step)
        end
      end
    end
  end
end
