# frozen_string_literal: true

# Not used here. psych loads these, and psych is now loaded only for an app with settings. Without them, a check of an app that
# names one of these encodings, or that uses Date or StringIO and never requires it, would pass or fail by whether the app has a
# pinky.yml (#363). With them, the check says that the require is missing, either way. Psych 5.1, of Ruby 3.3, loads stringio too.
# Ruby reads a file of its own for each encoding, the first time that it is looked up.
require "date"
require "stringio"
Encoding.find("UTF-16LE")
Encoding.find("UTF-16BE")

module Pinky
  module Internal
    module CLI
      # The app's settings file, `pinky.yml`, beside `app.rb`: how far Pinky searches the app and single modules (RFC
      # 0012, RFC 0023), and which integers it tries (RFC 0017). It is optional, and so is every line in it. Only pnk reads it, as
      # plain values: nothing in it is run. A mistake in it raises Failure, so that it never reads as the defaults.
      class Settings
        FILE = "pinky.yml"
        # The same name with YAML's other ending. Read by nobody, so it is refused: its bounds would seem to be used.
        MISNAMED = "pinky.yaml"

        # The bounds an app can set. Each is a whole number, at least 1.
        BOUNDS = %w[steps per_kind states inputs].freeze
        # What an app can set for itself and for one module: the bounds, and which integers are tried (RFC 0017).
        KEYS = [*BOUNDS, "values"].freeze

        # One search to run: `modules` get the level of their rules from it, and are searched `together` with every
        # module that flows link them to, under `bounds`.
        Planned = Data.define(:modules, :together, :bounds)

        # Reads the settings file of `folder` for an app that has `modules`. Without the file, every bound is Pinky's.
        def self.read(folder, modules)
          if File.file?(File.join(folder, MISNAMED))
            raise Failure.new("Pinky reads #{FILE}, and not #{MISNAMED}.",
                              File.file?(File.join(folder, FILE)) ? "move what you need from #{MISNAMED} to #{FILE}, then remove it." : "rename it to #{FILE}.")
          end
          new(text(folder), modules)
        end

        # Has Ruby load what it needs to read this YAML: files of its own, for encodings, and which ones depends on the
        # machine's language. A check does this before it listens for files, so that they aren't taken for the app's (#243).
        def self.warm_up(folder)
          text = text(folder)
          parsed(text) unless text.empty?
        rescue Failure
          nil # `read` says what is wrong.
        end

        # In UTF-8 whatever the locale, so that every machine reads the same file (#321).
        def self.text(folder)
          file = File.join(folder, FILE)
          File.file?(file) ? File.binread(file).force_encoding(Encoding::UTF_8) : ""
        end
        private_class_method :text

        # The YAML documents in `text`. Psych is loaded here, since it is slow to load and an app without settings doesn't
        # need it.
        def self.parsed(text)
          require "psych"
          begin
            Psych.parse_stream(text, filename: FILE).children
          rescue Psych::SyntaxError => e
            raise Failure.new("#{FILE} can't be read as YAML: #{e.problem} #{e.context}, at line #{e.line}.".squeeze(" "),
                              "correct that line, then run this again.")
          end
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

        # The file's one document, or nil for no file and for one with nothing but comments.
        def parse(text)
          return if text.empty?

          documents = Settings.parsed(text)
          wrong nil, "it holds #{documents.size} documents", "keep one, and remove the lines of ---." if documents.size > 1

          documents.first&.children&.first
        end

        def read_top(document)
          entries(document, "the file", "search: and the bounds under it").each do |key, value|
            unknown(key, %w[search], "the file") unless key.value == "search"
            read_search(value)
          end
        end

        def read_search(search)
          entries(search, "search:", "the bounds, such as states: 300_000").each do |key, value|
            next set(@app, key, value) if KEYS.include?(key.value)

            unknown(key, [*KEYS, "modules"], "search:") unless key.value == "modules"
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

            single = @single[name] = no_bounds
            entries(value, "#{name}:", "the bounds, such as steps: 6").each do |bound, given|
              unknown(bound, KEYS, "#{name}:") unless KEYS.include?(bound.value)
              set(single, bound, given)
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

        def set(bounds, key, node)
          name = key.value.to_sym
          bounds[name] = name == :values ? values(node) : bound(key, node)
        end

        # A scalar written without quotes, a tag or an anchor, or nil.
        def plain(node)
          node.value if node.is_a?(Psych::Nodes::Scalar) && node.plain && node.tag.nil? && node.anchor.nil?
        end

        def values(node)
          case plain(node)
          when "field_limits_and_samples" then :field_limits_and_samples
          when "field_limits" then :field_limits
          else
            wrong node, "values: is #{written(node)}, and it can only be field_limits_and_samples or field_limits",
                  "write values: field_limits to try each field's min: and max: only, or remove the line."
          end
        end

        def bound(key, node)
          number = plain(node)
          return number.delete("_").to_i if number&.match?(/\A[1-9](_?\d)*\z/)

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
