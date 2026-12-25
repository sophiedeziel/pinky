# frozen_string_literal: true

module Pinky
  module Internal
    # An app's files under app/, as RFC 0013 lays them out. The folder a file is in says its kind, so the order is known
    # before any file runs. Once all are loaded, each class is compared with its place.
    class Layout
      # What a module's folder holds: the class its files define, what a sentence calls one and several, and its place.
      Kind = Data.define(:base, :one, :many, :place)

      # A file that has a place: its path from the app's folder, what it holds, and the module's folder it belongs to.
      Source = Data.define(:path, :kind, :home)

      KINDS = [
        Kind.new(Event, "an event", "events", "events.rb"),
        Kind.new(Aggregate, "an aggregate", "aggregates", "aggregates/"),
        Kind.new(Operation, "an operation", "operations", "operations/"),
        Kind.new(Flow, "a flow", "flows", "flows/"),
        Kind.new(Listing, "a listing", "listings", "listings/")
      ].freeze

      # The order of loading: app/limits.rb, the modules' pages, then each kind.
      ORDER = [:limits, :page, *KINDS].freeze
      private_constant :Kind, :Source, :KINDS, :ORDER

      def initialize(folder)
        @folder = File.expand_path(folder)
      end

      def load
        unless File.directory?("#{@folder}/app")
          Internal.misdeclared "#{@folder} has no app/ folder", "give Pinky.load_app the app's folder, such as __dir__."
        end

        sources = files("app").map { |path| source(path) }
                              .sort_by { |source| [ORDER.index(source.kind) || 0, source.path.b] }
        sources.each_with_index { |source, before| run(source, sources.take(before)) }
        check(sources)
        nil
      end

      private

      # Every file under `inside`, but for hidden ones.
      def files(inside)
        Dir.children("#{@folder}/#{inside}").sort.flat_map do |name|
          next [] if name.start_with?(".")

          path = "#{inside}/#{name}"
          File.directory?("#{@folder}/#{path}") ? files(path) : [path]
        end
      end

      def source(path)
        cant_place path, "it isn't an .rb file", "remove it, or move it out of app/." unless path.end_with?(".rb")

        parts = path.delete_suffix(".rb").split("/").drop(1)
        home = parts.fetch(0)
        return Source.new(path:, kind: home == "limits" ? :limits : :page, home:) if parts.size == 1

        check_page(path, home)
        Source.new(path:, kind: kind_at(path, home), home:)
      end

      def check_page(path, home)
        cant_place path, "no module can be called Limits", "move the file to a module's folder." if home == "limits"
        return if File.file?("#{@folder}/app/#{home}.rb")

        cant_place path, "there is no app/#{home}.rb", "write the page, app/#{home}.rb, or move the file to a module's folder."
      end

      def kind_at(path, home)
        inside = path.delete_prefix("app/#{home}/")
        kind = KINDS.find do |each_kind|
          next inside == each_kind.place unless each_kind.place.end_with?("/")

          inside.start_with?(each_kind.place) && inside.count("/") == 1
        end
        return kind if kind

        places = KINDS.map(&:place).join(", ")
        cant_place path, "a module has no such place", "move it to one of the places in app/#{home}/: #{places}."
      end

      def cant_place(path, why, next_step) = Internal.misdeclared("Pinky can't place #{path}: #{why}", next_step)

      # `require`, so that a file which a test or app.rb has required already isn't run twice.
      def run(source, before)
        require "#{@folder}/#{source.path}"
      rescue NameError => e
        missing = e.message[/\Auninitialized constant ([\w:]+)/, 1]
        raise unless missing

        not_loaded(source, missing, before, e)
      end

      def not_loaded(source, missing, before, error)
        loaded = (before.map(&:kind).uniq - [source.kind]).map do |kind|
          case kind
          when :limits then "the limits"
          when :page then "the modules' pages"
          else kind.many
          end
        end
        # `class Passes::Issue` looks for Pass in Passes::Issue, though Passes has it.
        home = module_of(source.home)
        compact = home && missing.start_with?("#{home}::") && home.const_defined?(missing.split("::").last.to_s, false)
        next_step = if compact
                      "open the module, then the class: module #{home}, and the class inside it."
                    elsif source.kind.is_a?(Symbol)
                      "take what needs it out of #{source.path}, which loads before every kind, or correct the name."
                    else
                      "move the class in #{source.path} to the folder of its kind. If it is there already, correct the name."
                    end
        # Ruby's own suggestion, in words that pnk won't take for its own and print again.
        meant = error.detailed_message(highlight: false)[/^Did you mean\?(.*)/m, 1].to_s.split
        wrong = ArgumentError.new(["#{source.path} names #{missing}, which #{compact ? "it doesn't find" : "isn't loaded yet"}.",
                                   "Loaded before it: #{loaded.empty? ? "nothing" : loaded.join(", ")}.",
                                   *("Ruby suggests #{meant.join(" or ")}." if meant.any?), "Next: #{next_step}"].join("\n"))
        # The line at fault is the file's, not one of load_app's.
        wrong.set_backtrace(error.backtrace || [])
        # Without the cause, which Ruby would print after this message, with a backtrace of its own.
        raise wrong, cause: nil
      end

      # The Pinky module whose folder is `home`, if there is one.
      def module_of(home)
        Object.constants.each do |name|
          next unless Names.snake(name).name == home

          found = Object.const_get(name)
          # escape: Steep doesn't narrow a Ruby module by the module it extends.
          return _ = found if found.is_a?(Pinky::Module)
        end
        nil
      end

      def check(sources)
        check_limits if sources.any? { |source| source.kind == :limits }
        modules = sources.filter_map { |source| page_module(source) if source.kind == :page }
        defining = check_classes(sources, modules.map(&:to_s))
        sources.each { |source| check_defines(source) unless defining.include?(source.path) }
        # A module's own look-up, which raises for a name that nothing defines.
        modules.each { |mod| [*mod.exposes, *mod.offers].each { |name| mod.__send__(:operation, name) } }
      end

      def check_limits
        limits = Object.const_get(:Limits) if Object.const_defined?(:Limits, false)
        if limits.is_a?(Pinky::Module)
          Internal.misdeclared "app/limits.rb makes Limits a Pinky module, and no module can be called Limits",
                               "make it a plain Ruby module, or give the module another name and a page of its own."
        end
        return if limits.instance_of?(::Module)

        Internal.misdeclared "app/limits.rb doesn't define the module Limits", "define it, or remove the file."
      end

      def page_module(source)
        module_of(source.home) ||
          Internal.misdeclared("#{source.path} doesn't define the module #{camel(source.home)}, with extend Pinky::Module",
                               "define it, or move the file out of app/, such as to lib/.")
      end

      # Raises for the first class out of its place, among those defined by a file under app/ or in one of its modules.
      # Returns the paths of the files that define one.
      def check_classes(sources, modules)
        written = sources.to_h { |source| [File.realpath("#{@folder}/#{source.path}"), source.path] }
        KINDS.flat_map do |kind|
          classes(kind.base).filter_map do |name, file|
            parts = name.split("::")
            path = written[File.exist?(file) ? File.realpath(file) : file]
            next unless path || (parts.size > 1 && modules.include?(parts.first))

            check_place(kind, parts, path || file.delete_prefix("#{@folder}/"))
            path
          end
        end
      end

      def check_place(kind, parts, path)
        home = parts.size > 1 && parts.first != "Limits" ? Names.snake(parts.first).name : "<module>"
        place = kind.place.end_with?("/") ? "#{kind.place}#{Names.snake(parts.last)}.rb" : kind.place
        expected = "app/#{home}/#{place}"
        return if parts.size == 2 && path == expected

        next_step = if parts.size == 1
                      "move it to #{expected}, and open its module around it."
                    elsif path == expected
                      "define it right inside module #{parts.first}, not inside another constant."
                    else
                      "move it to #{expected}."
                    end
        Internal.misdeclared "#{parts.join("::")}, #{kind.one}, is defined in #{path}", next_step
      end

      # The name and the file of every class under `base`, by file.
      def classes(base)
        base.subclasses.flat_map { |found| [*defined_in(found), *classes(found)] }.sort_by { |name, file| [file, name] }
      end

      # A class is defined where its constant is first assigned. Nothing for a class that no constant leads to.
      def defined_in(found)
        name = found.name
        return [] unless name && !name.include?("#") && Object.const_defined?(name) && Object.const_get(name).equal?(found)

        file, = Object.const_source_location(name)
        file ? [[name, file]] : []
      end

      # A file of a kind that no class was found in.
      def check_defines(source)
        kind = source.kind
        return if kind.is_a?(Symbol)

        home = module_of(source.home)
        wanted = kind.place.end_with?("/") ? "#{home}::#{camel(File.basename(source.path, ".rb"))}" : "an event of #{home}"
        Internal.misdeclared "#{source.path} doesn't define #{wanted}", "define it, or remove the file."
      end

      def camel(name) = name.split("_").map(&:capitalize).join
    end
  end
end
