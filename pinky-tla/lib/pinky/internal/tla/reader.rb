# frozen_string_literal: true

module Pinky
  module Internal
    module TLA
      # Reads a spec into plain data, with every module that it uses. SANY parses it, so what Pinky compares with the code
      # is what TLC checks. Anything outside the part of TLA+ that Pinky reads raises NoAnswer, with its line (RFC 0016).
      class Reader
        # How many mistakes one message names.
        MOST = 10
        # What a module may declare, by SANY's names.
        READ = %w[OpDeclNode UserDefinedOpKind AssumeNode InstanceNode].freeze
        # What a person writes for the others.
        WRITTEN = { "ModuleNode" => "a module inside another one", "TheoremNode" => "THEOREM", "UseOrHideNode" => "a proof" }.freeze
        AXIOM = "AXIOM, which TLC never checks: write ASSUME"
        # A text, a comment to the end of the line, and a comment that can have others inside.
        APART = /"(?:[^"\\]|\\.)*+"|\\\*[^\n]*|(?<comment>\(\*(?:\g<comment>|(?!\*\)).)*+\*\))/m
        private_constant :MOST, :READ, :WRITTEN, :AXIOM, :APART

        def initialize(java, sany: SANY.new(java))
          @sany = sany
        end

        def read(spec, timeout: 120)
          xml = XML.read(@sany.xml(spec, timeout:), timeout:)
          entries = xml.child("context").children.to_h do |entry|
            [entry.uid, entry.children.find { |child| child.name != "UID" } || raise(XML::Unexpected, "an empty entry")]
          end
          @expressions = Expressions.new(entries)
          @unread = []
          units = entries.values.select { |entry| entry.name == "ModuleNode" && !theirs?(entry.called) }.to_h { |entry| [entry.called, unit(entry)] }
          files = units.keys.filter_map { |name| file(name, File.dirname(spec))&.then { |file| [name, file] } }.to_h
          files.each_value { |file| check_encoding(file) }
          assumptions = files.transform_values { |file| Reader.assumptions(File.read(file, encoding: "UTF-8")) }
          assumptions.each { |name, words| words.each { |line, word| @unread << [name, line, AXIOM] if word == "AXIOM" } }
          refuse(files) if @unread.any?
          # Each side was read apart, so a mistake in one of them shows.
          units.each do |name, unit|
            words = assumptions.fetch(name) { raise XML::Unexpected, "no file for the module #{name}" }
            raise XML::Unexpected, "other assumptions than in #{name}.tla" if unit.assumptions.map(&:line) != words.map(&:first)
          end
          Spec.new(name: xml.child("RootModule").text, modules: units, left_out: left_out(units, File.dirname(spec)))
        rescue XML::Unexpected => e
          raise NoAnswer.new("SANY's XML for #{spec} isn't what Pinky expects: #{e.message}.", XML::AGAIN)
        end

        private

        def theirs?(name) = Tools::STANDARD.include?(name) || name == Tools::PINKYS

        # Where TLC and SANY find a module: beside the spec, or else in the folder of the module that comes with Pinky. A
        # module inside another one has no file.
        def file(name, folder) = [folder, @sany.library].compact.map { |place| File.join(place, "#{name}.tla") }.find { |file| File.file?(file) }

        # SANY's XML doesn't tell an AXIOM from an ASSUME, and TLC never checks one. So each such word is taken from the file,
        # with its line, outside the comments and the texts. None of the three can be a name.
        def self.assumptions(text)
          inside = text[/-{4,} *MODULE.*/m].to_s
          before = text.delete_suffix(inside).count("\n")
          code = inside.gsub(APART) { |apart| apart.gsub(/[^\n]/, " ") }[/\A.*?={4,}/m].to_s
          code.lines.each_with_index.flat_map { |line, i| line.scan(/\b(?:ASSUME|ASSUMPTION|AXIOM)\b/).map { |word| [before + i + 1, word.to_s] } }
        end

        # The text of a module without its comments and texts, for when SANY can't read it.
        def self.code(text) = text[/-{4,} *MODULE.*/m].to_s.gsub(APART, " ")[/\A.*?={4,}/m].to_s

        # The constants that a module declares, by its text. A constant with parameters is named too.
        def self.constants(text)
          code(text).scan(/\bCONSTANTS?\b\s*((?:\w+\s*(?:\([_\s,]*\))?\s*,\s*)*\w+)/).flat_map { |(list)| list.to_s.scan(/(\w+)\s*(?:\([_\s,]*\))?\s*(?:,|\z)/).flatten }
        end

        def refuse(files)
          lines = @unread.uniq.sort.map { |unit, line, what| "  #{files.fetch(unit, "the module #{unit}")}:#{line}: #{what}" }
          more = "\n  and #{lines.size - MOST} more" if lines.size > MOST
          raise NoAnswer.new("Pinky doesn't read this part of TLA+:\n#{lines.first(MOST).join("\n")}#{more}",
                             "write it with the forms that Pinky reads, listed in RFC 0016, \"The part of TLA+ that Pinky reads\".")
        end

        # A module's requirements are in a file of their own (RFC 0016, "Where the spec lives"), and SANY doesn't open one that the
        # module doesn't name. A person writes them before the spec is there, so that is for whoever compares the spec to refuse.
        def left_out(units, folder)
          units.each_value.filter_map do |unit|
            name = "#{unit.name}Requirements"
            unit.name if File.file?(File.join(folder, "#{name}.tla")) && ![*unit.extends, *unit.instances.map(&:of)].include?(name)
          end
        end

        # Java reads each byte that isn't UTF-8 as the same character, so two different texts could look the same.
        def check_encoding(file)
          line = File.readlines(file, encoding: "UTF-8").index { |text| !text.valid_encoding? }
          raise NoAnswer.new("#{file}:#{line + 1} isn't UTF-8.", "save the file as UTF-8.") if line
        end

        # What a module takes from others through EXTENDS is in SANY's list too. It is left to the module that has it.
        def unit(node)
          name = node.called
          about, listed = node.inside.partition { |part| %w[uniquename extends].include?(part.name) }
          found = listed.map { |part| part.name.end_with?("Ref") ? @expressions.entry(part) : part }
          found = found.select { |part| part.name == "UserDefinedOpKind" ? own?(part, name) : part.file == name || part.name == "ModuleNode" }
          kinds = found.group_by(&:name)
          kinds.each { |kind, parts| parts.each { |part| note(name) { @expressions.unread(WRITTEN.fetch(kind, kind), part) } } unless READ.include?(kind) }
          declared = kinds.fetch("OpDeclNode", []).group_by { |part| Expressions.variable?(part) }

          Spec::Unit.new(name:, extends: about.flat_map(&:children).select { |part| part.name == "uniquename" }.map(&:text),
                         constants: names(name, declared.fetch(false, [])), variables: names(name, declared.fetch(true, [])),
                         assumptions: each(name, kinds["AssumeNode"]) { |part| assumption(part) },
                         definitions: each(name, kinds["UserDefinedOpKind"]) { |part| @expressions.definition(part) },
                         instances: each(name, kinds["InstanceNode"]) { |part| instance(part) })
        end

        # Not what it takes through EXTENDS or INSTANCE.
        def own?(definition, name)
          @expressions.entry(definition.child("originalOperator").only).equal?(definition) && @expressions.home(definition) == name
        end

        # What the block makes of each part, in the order of the file.
        def each(unit, parts) = (parts || []).sort_by(&:line).filter_map { |part| note(unit) { yield part } }

        # Keeps what can't be read, so that one run names them all.
        def note(unit)
          yield
        rescue Expressions::Unread => e
          @unread << [unit, e.line, e.message]
          nil
        end

        def names(unit, declarations)
          each(unit, declarations) do |part|
            @expressions.unread("a constant with parameters", part) unless part.child("arity").text == "0"
            [part.called, part.line]
          end.to_h
        end

        def assumption(node)
          name = @expressions.entry(node.child("definition").only).called if node.child?("definition")
          Spec::Assumption.new(name:, body: @expressions.read(node.child("body").only), line: node.line)
        end

        def instance(node)
          @expressions.unread("LOCAL", node) if node.child?("local")
          @expressions.unread("INSTANCE with parameters", node) unless node.child("params").children.empty?
          with = node.child("substs").children.to_h do |substitution|
            of, value = substitution.children
            raise XML::Unexpected, "half a substitution" unless of && value

            [@expressions.entry(of).called, @expressions.read(value)]
          end
          Spec::Instance.new(name: (node.called if node.child?("uniquename")), of: node.child("module").text, with:, line: node.line)
        end
      end
    end
  end
end
