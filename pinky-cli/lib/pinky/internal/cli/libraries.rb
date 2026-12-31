# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # The libraries that pnk loads for itself, and those that the app asks for (#363). pnk runs the app in its own process,
      # so a constant of a library that only pnk requires, such as Date, which psych loads, is there for the app too. Without
      # pnk, the same code raises NameError. A check names each such constant that the app's code uses.
      #
      # Each `require` from here on is noted, with the top-level constants that it adds. What `require "pinky"` loaded before
      # is the app's too, since the app requires Pinky.
      module Libraries
        # The constants that an app which requires Pinky has, before anything that is pnk's own.
        PINKY = Object.constants.freeze

        @added = {}
        # The order in which they started to load.
        @started = {}
        @asked = []
        @app = false

        # Notes the `require` of `name`, from the file `from`. A library that the app asks for, while it loads or later from
        # its own files, is the app's. So is a file of the app's that Pinky loads when it is first named.
        def self.required(name, from)
          @asked << name if @app || own?(from) || own?(name)
          before = Object.constants
          @started[name] ||= @started.size
          loaded = yield
          @added[name] = Object.constants - before if loaded
          loaded
        end

        # Loads the app with the block. Whatever it requires is the app's, and so is all that it adds.
        def self.loading_app(folder)
          @folder = "#{folder}/"
          @gems = Gem.path.select { |path| File.directory?(path) }.map { |path| "#{Layout.utf8(File.realpath(path))}/" }
          @app = true
          yield
        ensure
          @app = false
        end

        # What has to be corrected: each constant of a library that only pnk loaded, which the app's own code names, at the
        # first place that names it. `Date` is the app's own wherever the app makes a Date, such as `Passes::Date`.
        def self.unrequired
          has = PINKY | @asked.flat_map { |name| @added.fetch(name, []) }
          missing = @added.values.flatten.uniq - has
          return [] if missing.empty?

          named = Named.new
          sources.each do |file|
            text = File.read(file, encoding: "UTF-8")
            named.read(file.delete_prefix(@folder.to_s), text) if missing.any? { |name| text.include?(name.name) }
          end
          named.places.filter_map { |name, place| [name, place, library(name)] if missing.include?(name) }
        end

        # The app's own Ruby files that are loaded, which a gem installed inside its folder isn't.
        def self.sources
          $LOADED_FEATURES.map { |file| Layout.utf8(file) }.select { |file| file.end_with?(".rb") && own?(file) && File.file?(file) }.uniq
        end
        private_class_method :sources

        def self.own?(file)
          folder = @folder
          !!(folder && file&.start_with?(folder) && !file.start_with?(*@gems))
        end
        private_class_method :own?

        # The library to require for `constant`: of those that added it, the one that added the least, and else the first to
        # start loading. Date is in date, in date_core, which date loads, and in psych, which loads date.
        def self.library(constant)
          # escape: a constant in `missing` is in some library's.
          (_ = @added.select { |_, added| added.include?(constant) }.min_by { |name, added| [added.size, @started.fetch(name)] }).first
        end
        private_class_method :library

        # The top-level constants that the app's code names, each at the first place that names it: `Date`, unless the code
        # makes a Date of its own, and `::Date` always.
        class Named
          def initialize
            @bare = {}
            @top = {}
            @own = []
          end

          def read(path, text)
            require "prism"
            parsed = Prism.parse(text, filepath: path)
            walk(parsed.value, path) if parsed.success?
          end

          def places = @top.merge(@bare.except(*@own)) { |_, top, _| top }

          private

          def walk(node, path)
            case node
            when Prism::ConstantReadNode then @bare[node.name] ||= "#{path}:#{node.location.start_line}"
            when Prism::ConstantPathNode
              name = node.slice[/\A::([[:upper:]][[:word:]]*)/, 1]
              @top[name.to_sym] ||= "#{path}:#{node.location.start_line}" if name
            when Prism::ClassNode, Prism::ModuleNode then @own << node.constant_path.slice.split("::").last.to_s.to_sym
            when Prism::ConstantWriteNode then @own << node.name
            end
            node.compact_child_nodes.each { |child| walk(child, path) }
          end
        end

        # The `require` that each one below wraps, which Ruby or RubyGems defines.
        Kernel.alias_method(:pinky_required, :require)
        Kernel.send(:private, :pinky_required)
        Kernel.singleton_class.alias_method(:pinky_required, :require)
        Kernel.singleton_class.send(:private, :pinky_required)

        # Every `require`, wherever it is called from. Zeitwerk and bootsnap wrap `require` too, each with an alias of the one
        # it finds. On Ruby 4.0 that alias calls this method again, with the alias's name: then it is only the original.
        module Noted
          private

          def require(name)
            return pinky_required(name) unless __callee__ == :require

            Libraries.required(String(name), caller_locations(1, 1)&.first&.path) { super }
          end
        end
        Kernel.prepend(Noted)

        # `Kernel.require` too, which is Kernel's own copy of the method, and public (#410). An alias of it, such as Zeitwerk's,
        # calls this method again on every Ruby. `require_relative` needs nothing: the file that it loads is the app's own, or
        # a library's that a noted `require` loads.
        module NotedOnKernel
          def require(name)
            return pinky_required(name) unless __callee__ == :require

            Libraries.required(String(name), caller_locations(1, 1)&.first&.path) { super }
          end
        end
        Kernel.singleton_class.prepend(NotedOnKernel)
      end
    end
  end
end
