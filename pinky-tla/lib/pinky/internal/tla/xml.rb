# frozen_string_literal: true

require "rbconfig"

module Pinky
  module Internal
    module TLA
      # An element of SANY's XML, read in a process of its own.
      XML = Data.define(:name, :text, :children) do
        # @implements XML

        # Raises NoAnswer when the other process fails.
        def self.read(text, timeout:)
          Dir.mktmpdir("pinky-tla") do |folder|
            file = File.join(folder, "spec.xml")
            File.binwrite(file, text)
            done = Command.run(RbConfig.ruby, XML::SCRIPT, file, timeout:)
            raise NoAnswer.new("SANY's XML couldn't be read (#{done.ending}): #{done.err.scrub.lines.first&.strip}", XML::AGAIN) unless done.status.success?

            from(Marshal.load(done.out.b))
          end
        rescue Command::TookTooLong
          raise NoAnswer.new("Reading SANY's XML took more than #{timeout} s, so it was stopped.", "run this again when the machine is less busy.")
        rescue SystemCallError => e
          raise NoAnswer.new("SANY's XML couldn't be read: #{e.message}.", "correct that, then run this again.")
        end

        def self.from(plain)
          name, text, children = plain
          new(name:, text:, children: children.map { |child| from(child) })
        end

        def child?(name) = children.any? { |child| child.name == name }
        def child(name) = children.find { |child| child.name == name } || raise(XML::Unexpected, "no #{name} in #{self.name}")

        # What this element has inside, apart from where it is.
        def inside = children.reject { |child| XML::ABOUT.include?(child.name) }

        # The one element inside this one.
        def only
          first, *others = inside
          first && others.empty? ? first : raise(XML::Unexpected, "#{inside.size} elements in #{name}")
        end

        # What a …Ref points at, by its UID.
        def uid = child("UID").text

        # The name that SANY gives it.
        def called = child("uniquename").text

        # The module it is written in, and its first line.
        def file = child("location").child("filename").text
        def line = child("location").child("line").child("begin").text.to_i

        # Where it is written, or nil when SANY doesn't say.
        def place
          return unless child?("location")

          at = ->(name, side) { child("location").child(name).child(side).text.to_i }
          Spec::Place.new(unit: file, line: at.("line", "begin"), column: at.("column", "begin"), last_line: at.("line", "end"), last_column: at.("column", "end"))
        end
      end

      class XML
        # SANY's XML isn't as expected, so nothing can be said about the spec.
        class Unexpected < StandardError; end

        SCRIPT = File.expand_path("../../../../libexec/xml_to_data.rb", __dir__.to_s)
        ABOUT = %w[location level].freeze
        AGAIN = "run this again. If it happens again, tell Pinky's maintainers."
      end
    end
  end
end
