# frozen_string_literal: true

require "prism"

module Pinky
  module Internal
    module TLA
      class Export
        # Which fields of what it is given the block of a guard or a rule may read, taken from its source. The prover stops at the first thing
        # that it can't follow, so what it saw until there isn't all.
        #
        # Only `record.field` reads one field. A record that is used in any other way may be read whole. What a method of the app reads from
        # somewhere else than its arguments isn't seen.
        class Block
          # What a block may be made of. With anything else in it, such as self, @it or a method without a receiver, nobody can tell what it reads.
          KNOWN = [
            Prism::StatementsNode, Prism::ParenthesesNode, Prism::ArgumentsNode, Prism::AndNode, Prism::OrNode, Prism::IfNode, Prism::UnlessNode, Prism::ElseNode,
            Prism::ArrayNode, Prism::HashNode, Prism::KeywordHashNode, Prism::AssocNode, Prism::AssocSplatNode, Prism::SplatNode, Prism::RangeNode,
            Prism::StringNode, Prism::InterpolatedStringNode, Prism::EmbeddedStatementsNode, Prism::SymbolNode, Prism::RegularExpressionNode,
            Prism::IntegerNode, Prism::FloatNode, Prism::TrueNode, Prism::FalseNode, Prism::NilNode, Prism::ConstantReadNode, Prism::ConstantPathNode,
            Prism::LocalVariableReadNode, Prism::LocalVariableWriteNode
          ].freeze
          # They reach every local variable by its name, or call such a method by its name.
          REACHING = %i[binding eval instance_eval instance_exec class_eval send __send__ public_send method].freeze
          private_constant :KNOWN, :REACHING

          # The names of the fields that `block` may read of each of `kinds`, which are the classes of what it is given, in their order. Or nil
          # when that can't be told.
          def self.reads(block, kinds)
            found = blocks(block)
            return unless found.size == 1

            parameters = found.fetch(0).parameters
            names = plain_names(parameters.parameters) if parameters.is_a?(Prism::BlockParametersNode) && parameters.locals.empty?
            return unless names && names == block.parameters.map(&:last) && names.size <= kinds.size

            new(names.zip(kinds).to_h).read(found.fetch(0).body)
          end

          # The blocks that start on its line. With two there, Ruby doesn't say which one it is.
          def self.blocks(block)
            file, line = block.source_location
            return [] unless file && line && File.file?(file)

            parsed = Prism.parse_file(file)
            return [] unless parsed.success?

            nodes = [parsed.value] #: Array[Prism::Node] # escape: Steep takes it for a list of that one class.
            nodes.each { |node| nodes.concat(node.compact_child_nodes) }
            nodes.filter_map { |node| node if (node.is_a?(Prism::BlockNode) || node.is_a?(Prism::LambdaNode)) && node.location.start_line == line }
          end

          # `|account, input|`, and nothing that takes a value apart.
          def self.plain_names(parameters)
            return unless parameters && parameters.compact_child_nodes == parameters.requireds && parameters.requireds.all?(Prism::RequiredParameterNode)

            parameters.requireds.map { |one| one.is_a?(Prism::RequiredParameterNode) ? one.name : raise(ArgumentError, "checked above") }
          end

          # Whether the parameters of a block inside the block are only names: a default could read a record.
          def self.plain?(parameters)
            parameters.nil? || (parameters.is_a?(Prism::BlockParametersNode) && !plain_names(parameters.parameters).nil?)
          end
          private_class_method :blocks, :plain_names, :new

          def initialize(kinds)
            @kinds = kinds
            @reads = kinds.transform_values { [] }
          end

          def read(body)
            known = body.nil? || look(body)
            @reads.values if known
          end

          private

          # Notes what this reads, and says whether all of it is known.
          def look(node)
            return call(node) if node.is_a?(Prism::CallNode)
            return false unless KNOWN.any? { |known| node.is_a?(known) }

            whole(node.name) if node.is_a?(Prism::LocalVariableReadNode)
            node.compact_child_nodes.all? { |child| look(child) }
          end

          def call(node)
            receiver = node.receiver
            name = receiver.name if receiver.is_a?(Prism::LocalVariableReadNode)
            return false if receiver.nil? || (REACHING.include?(node.name) && !@kinds.key?(name))

            block = node.block
            return false if block.is_a?(Prism::BlockNode) && !Block.plain?(block.parameters)

            inside = [node.arguments, block.is_a?(Prism::BlockNode) ? block.body : block].compact
            if name && @kinds.key?(name) && inside.empty? && reader?(@kinds.fetch(name), node.name)
              @reads[name] |= [node.name]
              return true
            end
            look(receiver) && inside.all? { |one| look(one) }
          end

          def whole(name)
            @reads[name] = @kinds.fetch(name).fields.map { |field| field.name.to_sym } if @kinds.key?(name)
          end

          # Whether a method is the reader that Pinky made for a field. The app can put one of its own in that place.
          def reader?(kind, name)
            kind.fields.any? { |field| field.name.to_sym == name } && kind.instance_method(name).source_location&.first == Value.instance_method(:field_values).source_location&.first
          end
        end
      end
    end
  end
end
