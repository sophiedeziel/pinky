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
      # 0012, RFC 0023), which integers it tries (RFC 0017), and what the ratchet lets go backwards (RFC 0016). It is optional,
      # and so is every line in it. Only pnk reads it, as plain values: nothing in it is run. A mistake in it raises Failure,
      # so that it never reads as the defaults.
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

        # What `ratchet:` can say of a module (RFC 0016, "Loosening it"), and those that come later.
        RATCHET = %w[retire lower search tried_values].freeze
        LATER = { "accept" => "with the part of the ratchet for modules that have a spec" }.freeze
        # What `retire:` and `lower:` name beside a rule: a row of a spec, by its group as the progress report prints it. The
        # others are declarations of a spec, which come later.
        ROWS = %w[action flow part requirement invariant postcondition record start environment].freeze
        NAMED_LATER = %w[field status code].freeze

        # Reads the settings file of `folder` for an app that has `modules`. Without the file, every bound is Pinky's.
        def self.read(folder, modules)
          refuse_misnamed(folder)
          new(text(folder), modules)
        end

        # `ratchet:` and `defining:` of a file's text, for an app whose modules have these names. `search:` isn't read: `pnk
        # diff` doesn't load the app, and `pnk check` says what is wrong there.
        def self.ratchet_of(text, names) = new(text, [], names:, search: false).ratchet

        # The same, from the file in `folder`.
        def self.ratchet_in(folder, names)
          refuse_misnamed(folder)
          ratchet_of(text(folder), names)
        end

        def self.refuse_misnamed(folder)
          return unless File.file?(File.join(folder, MISNAMED))

          raise Failure.new("Pinky reads #{FILE}, and not #{MISNAMED}.",
                            File.file?(File.join(folder, FILE)) ? "move what you need from #{MISNAMED} to #{FILE}, then remove it." : "rename it to #{FILE}.")
        end
        private_class_method :refuse_misnamed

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

        # `names` are those of the app's modules, and `search` whether to read `search:`.
        def initialize(text, modules, names: modules.map { |mod| mod.name.to_s }, search: true)
          @modules = modules
          @names = names
          @search = search
          @app = no_bounds
          @single = {}
          @ratchet = Ratchet::Written.none
          document = parse(text)
          read_top(document) if document
        end

        # What `ratchet:` and `defining:` say.
        attr_reader :ratchet

        # The bounds that `mod` is searched with. Each one is looked up on its own: the module's, else the app's, else
        # Pinky's.
        def bounds(mod) = Search::BOUNDS.with(**@app, **@single.fetch(mod.name.to_s, no_bounds), kept: kept(mod))

        # The searches to run, in the order of the modules. Linked modules with the same bounds share one search, so an
        # app that sets nothing for single modules pays once per linked group.
        def searches
          Search.linked(@modules).flat_map do |together|
            together.group_by { |mod| bounds(mod) }.map { |bounds, modules| Planned.new(modules:, together:, bounds:) }
          end
        end

        private

        def no_bounds = {}
        def nothing_kept = {}

        # The numbers that `keep:` has the search go on giving each call of `mod`, by the call and the field (RFC 0016). It
        # names a call that anyone may call, and a whole-number input of it, as pnk diff prints them.
        def kept(mod)
          # escape: a module says what a name stands for in a private method, as its calls do.
          home = _ = mod
          found = nothing_kept
          @ratchet.of(mod.name.to_s).keep.each do |entry|
            name = mod.exposes.find { |one| one.name == entry.call }
            called = home.__send__(:_operation, name) if name
            field = Internal.inputs(called).find { |one| one.name.name == entry.input } if called && !(called < Pinky::Listing)
            unless field && field.type == Integer
              raise Failure.new("#{FILE}, line #{entry.line}: #{entry} names no whole-number input of a call that anyone may call in #{mod}.",
                                "write the call and its input as pnk diff prints them, such as input: use_rides.rides.")
            end
            (found[called] ||= {})[field.name] = [*found.dig(called, field.name), *entry.values]
          end
          found
        end

        # The file's one document, or nil for no file and for one with nothing but comments.
        def parse(text)
          return if text.empty?

          documents = Settings.parsed(text)
          wrong nil, "it holds #{documents.size} documents", "keep one, and remove the lines of ---." if documents.size > 1

          documents.first&.children&.first
        end

        def read_top(document)
          entries(document, "the file", "search: and the bounds under it").each do |key, value|
            case key.value
            when "search" then read_search(value) if @search
            when "ratchet" then read_ratchet(value)
            when "defining" then read_defining(value)
            else unknown(key, %w[search ratchet defining], "the file")
            end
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
          entries(modules, "modules:", "a module's name, and its bounds under it").each do |key, value|
            name = module_name(key)
            single = @single[name] = no_bounds
            entries(value, "#{name}:", "the bounds, such as steps: 6").each do |bound, given|
              unknown(bound, KEYS, "#{name}:") unless KEYS.include?(bound.value)
              set(single, bound, given)
            end
          end
        end

        def module_name(key)
          name = key.value
          return name if @names.include?(name)

          meant = Names.closest(name, @names.map(&:to_sym))
          wrong key, "the app has no module #{name}#{". Did you mean #{meant}?" if meant}",
                "write a module's full Ruby name#{": the app has #{@names.join(", ")}" if @names.any?}."
        end

        # RFC 0016, "Loosening it". Each module has what it may lose.
        def read_ratchet(ratchet)
          modules = entries(ratchet, "ratchet:", "a module's name, and what it may lose under it").to_h do |key, value|
            name = module_name(key)
            [name, read_allowed(name, value)]
          end
          @ratchet = @ratchet.with(modules:)
        end

        def read_allowed(name, node)
          allowed = Ratchet::Allowed.none
          place = "#{name}:"
          entries(node, place, "retire:, lower:, search: or tried_values:").each do |key, value|
            later(key, place)
            unknown(key, RATCHET, place) unless RATCHET.include?(key.value)
            allowed = case key.value
                      when "retire", "lower"
                        lower = key.value == "lower"
                        found = listed(value, "#{key.value}:") { |entry| rule(entry, "#{key.value}:", lower:) }
                        rules = found.filter_map { |entry| entry if entry.is_a?(Ratchet::Rule) }
                        rows = [*allowed.rows, *found.filter_map { |entry| entry if entry.is_a?(Ratchet::Row) }]
                        lower ? allowed.with(lower: rules, rows:) : allowed.with(retire: rules, rows:)
                      when "search" then allowed.with(search: narrowed(value))
                      else
                        tried = listed(value, "tried_values:") { |entry| tried(entry) }
                        allowed.with(lose: tried.filter_map { |entry| entry if entry.is_a?(Ratchet::Lose) }, keep: tried.filter_map { |entry| entry if entry.is_a?(Ratchet::Keep) })
                      end
          end
          allowed
        end

        # A key that a later part of the ratchet reads. Refused, since it would seem to work.
        def later(key, place)
          comes = LATER[key.value]
          wrong key, "#{key.value}: under #{place} isn't built yet: it comes #{comes} (#184)", "remove the line, or write it once a version of Pinky reads it." if comes
        end

        # The entries of a list, each a mapping.
        def listed(node, place, &read)
          return [] if node.is_a?(Psych::Nodes::Scalar) && node.plain && node.value.empty?

          wrong node, "#{place} holds #{written(node)}, and no list", "write a list of entries, each in braces, such as - { rule: \"…\", of: Pass, because: \"…\" }." unless node.is_a?(Psych::Nodes::Sequence)
          node.children.map(&read)
        end

        # The keys of an entry, by name, with `because:` required.
        def keyed(node, place, known)
          found = entries(node, place, "#{known.map { |name| "#{name}:" }.join(", ")}").to_h do |key, value|
            if NAMED_LATER.include?(key.value) && place != "search:"
              wrong key, "#{key.value}: under #{place} names what a spec has, and that part of the ratchet isn't built yet (#184)", "remove the entry, or name a rule with rule: and of:."
            end
            unknown(key, known, place) unless known.include?(key.value)
            [key.value, value]
          end
          wrong node, "an entry under #{place} has no because:", "say why, with because: \"…\". Every reason is required." unless found.key?("because")
          found
        end

        def rule(node, place, lower:)
          keys = keyed(node, place, [*ROWS, *(lower ? %w[rule of to because] : %w[rule of because])])
          return row(node, place, keys, lower:) if (keys.keys & ROWS).any?

          %w[rule of].each { |needed| wrong node, "an entry under #{place} has no #{needed}:", "name the rule by its sentence, with rule:, and by what declares it, with of:." unless keys.key?(needed) }
          to = (level(keys["to"] || wrong(node, "an entry under lower: has no to:", "say down to which level, such as to: searched.")) if lower)
          Ratchet::Rule.new(sentence: text(keys.fetch("rule"), "rule:"), of: name(keys.fetch("of"), "of:"), to:, because: text(keys.fetch("because"), "because:"), line: line(node))
        end

        # A row of a spec, named by its group and its name (RFC 0016, "Loosening it"), such as { action: Board, because: "…" }.
        def row(node, place, keys, lower:)
          groups = keys.keys & ROWS
          wrong node, "an entry under #{place} names #{groups.map { |group| "#{group}:" }.join(" and ")}", "name one row of the spec in each entry." if groups.size > 1
          wrong node, "an entry under #{place} names a row of the spec and a rule", "name a row, such as action: Board, or a rule with rule: and of:, in each entry." if keys.key?("rule") || keys.key?("of")
          group = groups.fetch(0)
          to = (row_level(keys["to"] || wrong(node, "an entry under lower: has no to:", "say down to which level, such as to: searched.")) if lower)
          Ratchet::Row.new(group:, name: text(keys.fetch(group), "#{group}:"), to:, because: text(keys.fetch("because"), "because:"), line: line(node))
        end

        # The levels of a row that is done, as the progress report says them.
        ROW_LEVELS = %w[proved searched vacuous design_only runtime].freeze
        private_constant :ROW_LEVELS

        def row_level(node)
          level = plain(node)
          return level if level && ROW_LEVELS.include?(level)

          wrong node, "to: is #{written(node)}, and the level of a row is one of #{ROW_LEVELS.join(", ")}", "write the level that the row may go down to, such as to: searched."
        end

        def level(node)
          level = plain(node)
          known = Levels::KNOWN.map(&:to_s)
          return level if level && known.include?(level)

          wrong node, "to: is #{written(node)}, and a level is one of #{known.join(", ")}", "write the level that the rule may go down to, such as to: searched."
        end

        def narrowed(node)
          keys = keyed(node, "search:", [*BOUNDS, "values", "because"])
          bounds = keys.slice(*BOUNDS).to_h { |key, value| [key.to_sym, bound(Psych::Nodes::Scalar.new(key), value)] }
          values = values(keys.fetch("values")) if keys.key?("values")
          wrong node, "search: under ratchet: names no bound", "write the bounds that the search may go down to, such as search: { steps: 4, because: \"…\" }." if bounds.empty? && values.nil?
          Ratchet::Bounds.new(bounds:, values:, because: text(keys.fetch("because"), "because:"), line: line(node))
        end

        # An entry under tried_values:, with either lose: or keep:.
        def tried(node)
          keys = keyed(node, "tried_values:", %w[input lose keep because])
          input = name(keys["input"] || wrong(node, "an entry under tried_values: has no input:", "name the call and its input, such as input: use_rides.rides."), "input:")
          call, dot, field = input.rpartition(".")
          wrong keys.fetch("input"), "input: is #{input.inspect}, and it names a call and its input with a dot between", "write them as pnk diff prints them, such as input: use_rides.rides." if dot.empty? || call.empty? || field.empty?
          given = keys.slice("lose", "keep")
          wrong node, "an entry under tried_values: has both lose: and keep:", "write one entry for the values that may go, with lose:, and one for those that the search keeps trying, with keep:." if given.size > 1
          key, values = given.first || wrong(node, "an entry under tried_values: has no lose: or keep:", "list the values that may go, such as lose: [9, 10], or those that the search keeps trying, such as keep: [9, 10].")
          # The search of another module's call is that module's to keep.
          wrong keys.fetch("input"), "keep: names #{call}, a call of another module", "write the entry under ratchet: for the module that exposes #{call.rpartition(".").last}." if key == "keep" && call.include?(".")
          entry = key == "keep" ? Ratchet::Keep : Ratchet::Lose
          entry.new(call:, input: field, values: numbers(values, "#{key}:"), because: text(keys.fetch("because"), "because:"), line: line(node))
        end

        def numbers(node, key)
          unless node.is_a?(Psych::Nodes::Sequence) && node.children.any?
            wrong node, "#{key} holds #{written(node)}, and no list of values", "list them in brackets, such as #{key} [9, 10]."
          end
          node.children.map do |value|
            number = plain(value)
            next number.delete("_").to_i if number&.match?(/\A-?\d(_?\d)*\z/)

            wrong value, "#{key} has #{written(value)}, and only whole numbers are tried", "write whole numbers, such as #{key} [9, 10]."
          end
        end

        # A text that a person writes, in quotes or not. It can't be empty.
        def text(node, key)
          value = node.value if node.is_a?(Psych::Nodes::Scalar) && node.tag.nil? && node.anchor.nil?
          return value if value && !value.strip.empty?

          wrong node, "#{key} is #{written(node)}, and it needs a text", key == "because:" ? "say why, with because: \"…\". Every reason is required." : "write it as pnk diff prints it, in quotes."
        end

        # A name as the contract has it, without quotes.
        def name(node, key)
          plain(node) || wrong(node, "#{key} is #{written(node)}, and it takes a name without quotes", "write it as pnk diff prints it, such as #{key} Pass.")
        end

        # RFC 0016, "Defining and implementing are separate".
        def read_defining(node)
          entries(node, "defining:", "approvers: and protected:").each do |key, value|
            unknown(key, %w[approvers protected], "defining:") unless %w[approvers protected].include?(key.value)
            texts = listed(value, "#{key.value}:") { |one| text(one, "#{key.value}:") }
            @ratchet = key.value == "approvers" ? @ratchet.with(approvers: texts) : @ratchet.with(protected: texts.map { |path| path.delete_prefix("./") })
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
