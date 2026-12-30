# frozen_string_literal: true

module Pinky
  module Internal
    class Contract
      # The values of constants that the app's code writes out (RFC 0022, "Which constants have their value recorded"). They
      # are worked out from the text of the files under app/, and never taken from the running program, which may have read
      # a key: a mistake here leaves a value out, and lets none in. So what isn't listed here isn't written out.
      class WrittenOut
        MATH = %i[+ - * / % ** << >> & | ^ ~ -@ +@].freeze
        # What stands for a value that isn't written out, since nil could be mistaken for one.
        NOT = Object.new.freeze
        private_constant :MATH

        # `folder` is the app's.
        def initialize(folder)
          @inside = "#{File.realpath(folder)}/app/"
          @parsed = Hash.new
          @values = Hash.new.compare_by_identity
        end

        # The value of the constant `name` of `home`, or NOT. Each is worked out once: a chain in which every constant names the
        # one before twice would else take twice as long with each more (printfarm, on #298).
        def value(home, name)
          known = (@values[home] ||= nothing_known)
          return known.fetch(name) if known.key?(name)

          # What stands while it is worked out. A constant that comes back to itself has no value, and neither has any that
          # needs it, wherever the reading began: a value needs all of its parts.
          known[name] = NOT
          known[name] = worked_out(home, name)
        end

        private

        def nothing_known = {}

        def worked_out(home, name)
          return NOT if home.autoload?(name, false)

          written = assigned(home, name) or return NOT
          said = read(written.value, home)
          # A text or a list can be changed after it is assigned.
          same?(said, home.const_get(name, false)) ? said : NOT
        rescue SystemCallError, NameError, ZeroDivisionError, RangeError, TypeError, ArgumentError
          # The line can't be found or read, or the program had other values when it came by.
          NOT
        end

        # The one line that assigns the constant, right in the body of a module or a class of a file under app/.
        def assigned(home, name)
          file, line = home.const_source_location(name, false)
          return unless file && line && File.file?(file) && File.realpath(file).start_with?(@inside)

          found = lines(file).select { |node| node.name == name && node.location.start_line == line }
          found.first if found.size == 1
        end

        def lines(file)
          @parsed[file] ||= begin
            require "prism"
            parsed = Prism.parse_file(file)
            parsed.success? ? bodies(parsed.value.statements).filter_map { |node| node if node.is_a?(Prism::ConstantWriteNode) } : []
          end
        end

        def bodies(statements)
          return [] unless statements.is_a?(Prism::StatementsNode)

          statements.body.flat_map { |node| node.is_a?(Prism::ModuleNode) || node.is_a?(Prism::ClassNode) ? bodies(node.body) : [node] }
        end

        def read(node, home)
          case node
          when Prism::IntegerNode, Prism::FloatNode, Prism::RationalNode, Prism::ImaginaryNode then node.value
          when Prism::StringNode then node.unescaped
          when Prism::InterpolatedStringNode then joined(node.parts)
          when Prism::ArrayNode then all(node.elements, home)
          when Prism::ParenthesesNode then alone(node.body, home)
          when Prism::ConstantReadNode, Prism::ConstantPathNode
            owner, name = place(node.slice, home)
            owner && name ? value(owner, name) : NOT
          when Prism::CallNode then call(node, home)
          else NOT
          end
        end

        # A text written in pieces, such as a heredoc, with nothing inserted.
        def joined(parts)
          texts = parts.filter_map { |part| part.unescaped if part.is_a?(Prism::StringNode) }
          texts.size == parts.size ? texts.join : NOT
        end

        def alone(body, home)
          return NOT unless body.is_a?(Prism::StatementsNode) && body.body.size == 1

          read(body.body.fetch(0), home)
        end

        def all(nodes, home)
          values = nodes.map { |node| read(node, home) }
          values.any? { |one| NOT.equal?(one) } ? NOT : values
        end

        # Arithmetic on numbers, or .freeze.
        def call(node, home)
          receiver = node.receiver
          return NOT if receiver.nil? || node.block

          on = read(receiver, home)
          return on if node.name == :freeze && node.arguments.nil?

          with = (node.arguments&.arguments || []).map { |argument| read(argument, home) }
          MATH.include?(node.name) && on.is_a?(Numeric) && with.all?(Numeric) ? on.public_send(node.name, *with) : NOT
        end

        # Which module has the constant that `path` names in the body of `home`, and its name: as Ruby looks it up, in the
        # modules around it, then in what it includes. Taken from the text, since the Prism of Ruby 3.3 has no names for them.
        def place(path, home)
          above, colons, last = path.rpartition("::")
          return owner(colons.empty? ? seen_from(home) : [Object], last.to_sym) if above.empty?

          from, name = place(above, home)
          inside = from.const_get(name, false) if from && name && !from.autoload?(name, false)
          owner(inside.ancestors, last.to_sym) if ::Module === inside
        end

        def seen_from(home)
          names = home.name.to_s.split("::")
          around = (1...names.size).map { |size| Object.const_get(names.take(size).join("::")) }
          [home, *around.reverse, *home.ancestors, Object]
        end

        def owner(modules, name)
          found = modules.find { |mod| mod.const_defined?(name, false) }
          [found, name] if found
        end

        # `held` is what the program has, which may be anything.
        def same?(said, held)
          return false if NOT.equal?(said)
          return ::Array === held && held.size == said.size && said.zip(held).all? { |one, other| same?(one, other) } if said.is_a?(::Array)

          said.class === held && said.eql?(held)
        end
      end
    end
  end
end
