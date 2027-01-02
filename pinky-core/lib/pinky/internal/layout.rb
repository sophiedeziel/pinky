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

      # The order of loading: app/limits.rb, each module's file, then each kind.
      ORDER = [:limits, :module, *KINDS].freeze
      private_constant :Kind, :Source, :KINDS, :ORDER

      # The Pinky modules that no load_app has checked yet, each with the files that say it is one.
      # Without load_app nothing empties it, and it holds one entry per module.
      @unchecked = {}

      class << self
        attr_reader :unchecked

        # The real path of the loaded app's folder. None before load_app ends.
        attr_accessor :loaded
      end

      def initialize(folder)
        @folder = Layout.utf8(File.expand_path(folder))
      end

      # A path in UTF-8. Ruby gives some paths in the encoding of the locale, and it can't join or compare two paths that have
      # an accent and different encodings (#306). A path that isn't UTF-8 stays as it is.
      def self.utf8(path)
        utf8 = path.dup.force_encoding(Encoding::UTF_8)
        utf8.valid_encoding? ? utf8 : path
      end

      # The modules of the apps loaded so far, each one with its file under app/, in the order they were loaded. pnk reads
      # them, to know which modules an app has (RFC 0012).
      def self.modules = @modules ||= []

      # What `extend Pinky::BoundedContext` runs: load_app checks the module at its end, and once it has, it is checked here.
      def self.made(mod, file)
        file = utf8(file)
        folder = loaded
        folder ? check_module(mod, [file], folder) : (unchecked[mod] ||= []) << file
      end

      # Raises for a module made outside its file under app/, where nothing would check its layout. A test may make its own.
      def self.check_module(mod, files, folder)
        name = mod.name
        return if name && files.any? { |file| File.identical?(file, "#{folder}/app/#{Names.snake(name)}.rb") }

        # Where the module is defined decides, not where extend is called: a helper in test/ may call it for any module.
        # A module that no constant leads to has only the second.
        defined = defining_file(mod) || files.first.to_s
        defined = File.realpath(defined) if File.exist?(defined)
        tests_own = "#{folder}/test/"
        return if defined.start_with?(tests_own)

        file = (files.find { |each_file| !each_file.start_with?(tests_own) } || defined).delete_prefix("#{folder}/")
        tests = "A module that only tests use goes in a file under test/."
        unless name
          Internal.misdeclared "#{file} makes a module without a name a Pinky module, and Pinky finds a module's file by its name",
                               "write it as module Name, in app/<name>.rb. #{tests}"
        end

        own = name.split("::").last.to_s
        home = Names.snake(own)
        if own != name
          Internal.misdeclared "#{file} makes #{name} a Pinky module, and Pinky modules can't be nested in another module yet",
                               "make it a module of its own: module #{own} at the top level, in app/#{home}.rb, " \
                               "with its classes in app/#{home}/. #{tests}"
        end
        Internal.misdeclared "#{file} makes #{name} a Pinky module, and #{name}'s file is app/#{home}.rb",
                             "write module #{name} in app/#{home}.rb, with extend Pinky::BoundedContext, " \
                             "and put its classes in app/#{home}/. #{tests}"
      end

      # The file where the constant of a class or a module was last assigned. None when no constant leads to it.
      def self.defining_file(found)
        name = found.name
        return unless name && !name.include?("#") && Object.const_defined?(name) && Object.const_get(name).equal?(found)

        file = Object.const_source_location(name)&.first
        utf8(file) if file
      end

      # What a module of a loaded app runs for each constant added to it: nothing would check such a class, so it is
      # refused, and so is an autoload, which would add one at its first use.
      def self.refuse_later(mod, constant, folder)
        if mod.autoload?(constant, false)
          Internal.misdeclared "#{mod}::#{constant} is left to autoload, and an app is loaded whole",
                               "remove the autoload, and require the file instead."
        end

        found = mod.const_get(constant, false)
        kind = KINDS.find { |each_kind| found < each_kind.base } if found.is_a?(::Class)
        return unless kind

        # Another name for a class of the app adds nothing.
        own = found.to_s
        return if own != "#{mod}::#{constant}" && utf8(Object.const_source_location(own)&.first.to_s).start_with?("#{folder}/app/")

        file, = mod.const_source_location(constant, false)
        Internal.misdeclared "#{utf8(file.to_s).delete_prefix("#{folder}/")} adds #{mod}::#{constant}, #{kind.one}, " \
                             "after the app was loaded, so nothing checks its place",
                             "move it to #{place(kind, mod.to_s, constant.name)}."
      end

      # The file that a class of `kind` goes in.
      def self.place(kind, home, name)
        file = kind.place.end_with?("/") ? "#{kind.place}#{Names.snake(name)}.rb" : kind.place
        "app/#{home == "<module>" ? home : Names.snake(home).name}/#{file}"
      end

      # Returns the app's modules, in the order of their files under app/.
      def load
        unless File.directory?("#{@folder}/app")
          Internal.misdeclared "#{@folder} has no app/ folder", "create app/ there, with a module in it, or give Pinky.load_app the folder that has it."
        end

        # Until the check at the end, modules are only noted.
        Layout.loaded = nil
        sources = files("app").map { |path| source(path) }
                              .sort_by { |source| [ORDER.index(source.kind) || 0, source.path.b] }
        sources.each_with_index { |source, before| run(source, sources.take(before)) }
        folder = File.realpath(@folder)
        modules = check(sources, folder)
        # Once every file has run, every flow and every part is known, so the message names all that close a circle (RFC 0036).
        Circle.check(Circle.flows_of(modules), folder)
        Layout.unchecked.clear
        Layout.loaded = folder
        Layout.modules.concat(modules - Layout.modules)
        modules.each { |mod| mod.__send__(:_loaded_from, folder) }
      end

      private

      # Every file under `inside`, but for hidden ones.
      def files(inside)
        Dir.children("#{@folder}/#{inside}").map { |name| Layout.utf8(name) }.sort.flat_map do |name|
          next [] if name.start_with?(".")

          path = "#{inside}/#{name}"
          File.directory?("#{@folder}/#{path}") ? files(path) : [path]
        end
      end

      def source(path)
        cant_place path, "it isn't an .rb file", "remove it, or move it out of app/." unless path.end_with?(".rb")

        parts = path.delete_suffix(".rb").split("/").drop(1)
        home = parts.fetch(0)
        return Source.new(path:, kind: home == "limits" ? :limits : :module, home:) if parts.size == 1

        check_module_file(path, home)
        Source.new(path:, kind: kind_at(path, home), home:)
      end

      def check_module_file(path, home)
        cant_place path, "no module can be called Limits", "move the file to a module's folder." if home == "limits"
        return if File.file?("#{@folder}/app/#{home}.rb")

        cant_place path, "there is no app/#{home}.rb", "write the module's file, app/#{home}.rb, or move this one to a module's folder."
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

      # The file that Ruby's line is in, which is another one when `source` required it.
      def failed_in(source, error)
        file = Layout.utf8(error.backtrace&.first.to_s)[/\A(.+?):\d+/, 1]
        root = "#{File.realpath(@folder)}/"
        file&.start_with?(root) ? file.delete_prefix(root) : source.path
      end

      def not_loaded(source, missing, before, error)
        loaded = (before.map(&:kind).uniq - [source.kind]).map do |kind|
          case kind
          when :limits then "the limits"
          when :module then "each module's file"
          else kind.many
          end
        end
        # `class Passes::Issue` looks for Pass in Passes::Issue, though Passes has it.
        home = module_of(source.home)
        compact = home && missing.start_with?("#{home}::") && home.const_defined?(missing.split("::").last.to_s, false)
        path = failed_in(source, error)
        next_step = if compact
                      "open the module, then the class: module #{home}, and the class inside it."
                    elsif (misplaced = in_module_file(source, path, missing))
                      misplaced
                    elsif (shared = shared_constant(source, path, missing) || own_constant(source, path, missing, error))
                      shared
                    elsif source.kind.is_a?(Symbol)
                      "take what needs it out of #{path}, which loads before the modules' events and classes, or correct the name."
                    else
                      "move the class in #{path} to the place for what it is: events.rb, aggregates/, operations/, flows/ or listings/. If it is there already, correct the name."
                    end
        # Ruby's own suggestion, in words that pnk won't take for its own and print again.
        meant = error.detailed_message(highlight: false)[/^Did you mean\?(.*)/m, 1].to_s.split
        wrong = ArgumentError.new(["#{path} names #{missing}, which #{compact ? "it doesn't find" : "isn't loaded yet"}.",
                                   "Loaded before it: #{loaded.empty? ? "nothing" : loaded.join(", ")}.",
                                   *("Ruby suggests #{meant.join(" or ")}." if meant.any?), "Next: #{next_step}"].join("\n"))
        # The line at fault is the file's, not one of load_app's.
        wrong.set_backtrace(error.backtrace || [])
        # Without the cause, which Ruby would print after this message, with a backtrace of its own.
        raise wrong, cause: nil
      end

      # What to do when it is a class of a kind, written in the module's file, that names what isn't loaded yet: the class
      # is what has to move (#106). None for any other code there.
      def in_module_file(source, path, missing)
        home, name, *deeper = missing.split("::")
        mod = module_of(source.home)
        return unless source.kind == :module && path == source.path && mod && home == mod.to_s && name && deeper.any?

        found = mod.const_get(name, false) if mod.const_defined?(name, false)
        kind = KINDS.find { |each_kind| found < each_kind.base } if found.is_a?(::Class)
        "move #{found}, #{kind.one}, to #{Layout.place(kind, mod.to_s, name.to_s)}." if kind
      end

      # What to do when files of the module's folder give the missing constant a value: classes share it, so it goes in the
      # module's file (#106). Read from the files, since they may not be loaded yet.
      def shared_constant(source, path, missing)
        *inside, name = missing.split("::")
        return unless name && inside.first && Names.snake(inside.fetch(0)).name == source.home
        # `Order::MOST`, read from another file than Order's, asks Order for it, and the module's file wouldn't help.
        return if inside.size > 1 && !written_in?(inside.join("::"), path)

        folder = "app/#{source.home}"
        return unless File.directory?("#{@folder}/#{folder}")

        found = files(folder).to_h { |file| [file, assigned(file, name)] }.reject { |_, values| values.empty? }
        return if found.empty?

        # Only one of the classes may have forgotten its own, and would then take another's value without a word (#216).
        several = found.sum { |_, values| values.size } > 1
        from = found.keys.join(" and ")
        named = found.values.flatten.map { |value| classes_named(value, source.home) }
        classes = named.flatten.uniq
        # The reader may choose a value that names no class, which moves as it is (#291).
        some = classes.any? && named.any?(&:empty?)
        share = share(name, several ? "one" : "#{name} from #{from}", source.home, some ? [] : classes)
        return share unless several

        if some
          mod = module_of(source.home)
          share += " If that one names #{classes.join(" or ")}, write it as a method there instead, def self.#{method_for(name, mod)}, and call #{mod}.#{method_for(name, mod)}."
        end
        choose = "choose the #{name} that #{path} needs, since #{from} #{found.size > 1 ? "each assign one" : "assigns several"}. "
        # In the module's own file, a value of its own is the shared one.
        return "#{choose}Then #{share}" if path == "app/#{source.home}.rb"

        "#{choose}" \
        "For a value of its own, assign #{name} in #{path}, above the line that reads it. To share one, #{share}"
      end

      # How the module's classes share a constant. The module's file loads before `classes`, which its value names, so a
      # constant there can't name them, and a method can (RFC 0013).
      def share(name, what, home, classes)
        file = "the module's file, app/#{home}.rb"
        return "move #{what} to #{file}. Every class of the module then finds it as #{name}." if classes.empty?

        mod = module_of(home)
        method = method_for(name, mod)
        later = classes.reject { |one| mod&.const_defined?(one, false) }
        "write #{what} as a method in #{file}: def self.#{method}. A constant there can't name #{classes.join(" and ")}, which #{classes.size > 1 ? "load" : "loads"} later. " \
        "Every class of the module then calls #{mod}.#{method}" \
        "#{", but only in code that a call runs, such as decide, since #{later.join(" and ")} #{later.size > 1 ? "aren't" : "isn't"} loaded yet here either" if later.any?}."
      end

      # What to do when the module's file gives a constant a value that names a class of the module, which loads later (#291).
      def own_constant(source, path, missing, error)
        mod = module_of(source.home)
        name = missing.delete_prefix("#{mod}::")
        return unless mod && source.kind == :module && path == source.path && class_of?(mod, name, "app/#{source.home}")

        line = error.backtrace&.first.to_s[/:(\d+)/, 1].to_i
        node = shared_in(path).filter_map { |one| one if one.is_a?(Prism::ConstantWriteNode) }
                                    .find { |one| line.between?(one.location.start_line, one.location.end_line) }
        return unless node && shared?(node.name.name, node.value) && classes_named(node.value, source.home).include?(name)

        method = method_for(node.name.name, mod)
        "write #{node.name} as a method there: def self.#{method}. A constant there can't name #{name}, which loads later. " \
        "Every class of the module then calls #{mod}.#{method}."
      end

      # `def self.name` would replace Ruby's own.
      def method_for(name, mod)
        method = Names.snake(name).name
        mod.respond_to?(method, true) ? "shared_#{method}" : method
      end

      def written_in?(constant, path)
        file = Object.const_source_location(constant)&.first
        file ? File.identical?(file, "#{@folder}/#{path}") : false
      end

      # The values that the file's code assigns to the constant where the classes of a module could share it: at the top, in a
      # module's body, or in the body of a class of the module. Not a nested class's own, nor text such as a heredoc or what
      # is between =begin and =end. A name with a small letter counts only for a Data or a Struct, since
      # `RecordOffline = recording(:offline)` may be an operation. None for a file that doesn't parse.
      def assigned(path, name)
        return [] unless File.read("#{@folder}/#{path}", encoding: "UTF-8").include?(name)

        shared_in(path).filter_map do |node|
          case node
          when Prism::ConstantWriteNode, Prism::ConstantOrWriteNode
            node.value if node.name.name == name && shared?(name, node.value)
          when Prism::MultiWriteNode
            node.value if !name.match?(/[a-z]/) && node.lefts.any? { |left| left.is_a?(Prism::ConstantTargetNode) && left.name.name == name }
          end
        end
      end

      def shared?(name, value) = !name.match?(/[a-z]/) || value.slice.match?(/\A(?:Data\.define|Struct\.new)\b/)

      # Read only here, where the load has failed: no app pays for it otherwise.
      def shared_in(path)
        require "prism"
        parsed = Prism.parse(File.read("#{@folder}/#{path}", encoding: "UTF-8"))
        parsed.success? ? shared_nodes(parsed.value.statements, 0) : []
      end

      # The classes of the module's folder that a value names as it is assigned. What a lambda or a method names is looked up later.
      def classes_named(node, home)
        return [] if node.is_a?(Prism::LambdaNode) || node.is_a?(Prism::DefNode)
        unless node.is_a?(Prism::ConstantReadNode) || node.is_a?(Prism::ConstantPathNode)
          inside = node.compact_child_nodes
          inside -= [node.block] if node.is_a?(Prism::CallNode) && runs_later?(node)
          return inside.flat_map { |child| classes_named(child, home) }
        end

        mod = module_of(home)
        # `::Pass` is outside the module.
        return [] if node.slice.start_with?("::") && !node.slice.start_with?("::#{mod}::")

        # `Passes::Pass` and `Pass::MOST` both need Pass. `self::MOST` and `shelf::MOST` start with no constant.
        name = node.slice.delete_prefix("::").delete_prefix("#{mod}::")[/\A[[:upper:]][[:word:]]*/]
        name && class_of?(mod, name, "app/#{home}") ? [name] : []
      end

      # Whether the call's block is kept for later, unlike that of `map`.
      def runs_later?(call)
        return %i[lambda proc].include?(call.name) unless call.receiver

        call.name == :new && %w[Proc Hash].include?(call.receiver&.slice)
      end

      # Until it is loaded, an event is found in events.rb, and any other class by its file, which has its name.
      def class_of?(mod, name, folder)
        unless mod&.const_defined?(name, false)
          return true if files(folder).any? { |file| File.basename(file, ".rb") == Names.snake(name).name }

          events = "#{@folder}/#{folder}/events.rb"
          return File.file?(events) && File.read(events, encoding: "UTF-8").match?(/^\s*class (?:\w+::)?#{Regexp.escape(name)}\b/)
        end

        found = mod.const_get(name, false)
        found.is_a?(::Class) && KINDS.any? { |kind| found < kind.base }
      end

      # The statements of a file, of its module's body and of the bodies of the module's classes. `depth` counts the names
      # around them: 1 in `module Passes`, 2 in a class of it, however the two are written.
      def shared_nodes(statements, depth)
        # escape: a file with no statements has none to give.
        body = statements.is_a?(Prism::StatementsNode) ? statements.body : [] #: Array[Prism::Node]
        body.flat_map do |node|
          next [node] unless node.is_a?(Prism::ModuleNode) || node.is_a?(Prism::ClassNode)

          inner = depth + node.constant_path.slice.delete_prefix("::").split("::").size
          deepest = node.is_a?(Prism::ClassNode) ? 2 : 1
          inner > deepest ? [] : shared_nodes(node.body, inner)
        end
      end

      # The Pinky module whose folder is `home`, if there is one.
      def module_of(home)
        # Sorted, since Ruby's own order isn't the same on every version, and two names can have one file (#238).
        Object.constants.sort.each do |name|
          next unless Names.snake(name).name == home

          found = Object.const_get(name)
          # escape: Steep doesn't narrow a Ruby module by the module it extends.
          return _ = found if found.is_a?(Pinky::BoundedContext)
        end
        nil
      end

      def check(sources, folder)
        check_limits if sources.any? { |source| source.kind == :limits }
        modules = sources.filter_map { |source| module_in(source) if source.kind == :module }
        modules.each { |mod| check_autoloads(mod) }
        Layout.unchecked.each { |mod, files| Layout.check_module(mod, files, folder) }
        # A module's own look-up, which raises for a name that nothing defines. Before the classes, so that the check of
        # their places sees every class that a call can reach.
        modules.each { |mod| mod.__send__(:_all_exposed).each { |name| mod.__send__(:_operation, name) } }
        defining = check_classes(sources, modules.map(&:to_s))
        sources.each { |source| check_defines(source) unless defining.include?(source.path) }
        modules
      end

      # Nothing waits for its first use, since nothing would check it (RFC 0011).
      def check_autoloads(mod)
        name = mod.__send__(:_inside).find { |constant| mod.autoload?(constant, false) }
        return unless name

        Internal.misdeclared "#{mod}::#{name} is left to autoload, and an app is loaded whole",
                             "remove the autoload, and define it in a file under app/ or require it from app.rb."
      end

      def check_limits
        limits = Object.const_get(:Limits) if Object.const_defined?(:Limits, false)
        if limits.is_a?(Pinky::BoundedContext)
          Internal.misdeclared "app/limits.rb makes Limits a Pinky module, and no module can be called Limits",
                               "make it a plain Ruby module, or give the module another name and a file of its own under app/."
        end
        return if limits.instance_of?(Module)

        Internal.misdeclared "app/limits.rb doesn't define the module Limits", "define it, or remove the file."
      end

      def module_in(source)
        found = module_of(source.home)
        return found if found

        small = Names.snake(source.home).name
        if small != source.home && module_of(small)
          Internal.misdeclared "#{source.path} is a module's file, and its name is written in small letters",
                               "name the file #{small}.rb."
        end
        Internal.misdeclared("#{source.path} doesn't define the module #{camel(source.home)}, with extend Pinky::BoundedContext",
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

            check_place(kind, parts, path || file.delete_prefix("#{@folder}/"), loaded: !path.nil?)
            path
          end
        end
      end

      # `loaded` is false for a file that Pinky didn't load, which `module_eval` may name although nothing is there.
      def check_place(kind, parts, path, loaded:)
        home = parts.size > 1 && parts.first != "Limits" ? parts.first.to_s : "<module>"
        expected = Layout.place(kind, home, parts.last.to_s)
        return if loaded && parts.size == 2 && path == expected

        next_step = if parts.size == 1
                      "move it to #{expected}, and open its module around it."
                    elsif path != expected
                      "move it to #{expected}."
                    elsif loaded
                      "define it right inside module #{parts.first}, not inside another constant."
                    else
                      "write #{expected}, and define it there."
                    end
        unread = ", which Pinky didn't load" unless loaded
        Internal.misdeclared "#{parts.join("::")}, #{kind.one}, is defined in #{path}#{unread}", next_step
      end

      # The name and the file of every class under `base`, by file.
      def classes(base)
        base.subclasses.flat_map { |found| [*defined_in(found), *classes(found)] }.sort_by { |name, file| [file, name] }
      end

      # Nothing for a class that no constant leads to.
      def defined_in(found)
        file = Layout.defining_file(found)
        file ? [[found.name.to_s, file]] : []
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
