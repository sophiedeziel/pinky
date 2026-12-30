# frozen_string_literal: true

# Reads the XML in the file ARGV[0], and writes it as nested arrays: the name of an element, its text, and its children.
# It runs in a process of its own, because Ruby's XML library refines Integer, and the prover then follows nothing (RFC
# 0016). It isn't in lib/, so that nothing loads it by mistake.
require "rexml/parsers/streamparser"
require "rexml/streamlistener"

# Makes the arrays as the elements come. A tree of REXML's own first would take half as long again, and has limits on how many < a
# text may have.
class Plain
  include REXML::StreamListener

  def initialize
    @roots = []
    @open = []
  end

  def tag_start(name, _attributes)
    element = [name, +"", []]
    (@open.empty? ? @roots : @open.last[2]) << element
    @open << element
  end

  def tag_end(_name) = @open.pop
  def text(text) = @open.last&.at(1)&.concat(text)
  # SANY writes a comment of the spec so.
  def cdata(text) = self.text(text)

  # REXML's stream parser takes a file with no element, or with two beside each other, for a whole one.
  def root
    abort "it has #{@roots.size} elements at its top, and not one" unless @roots.size == 1
    abort "its element #{@open.last[0]} never ends" if @open.any?

    @roots.first
  end
end

plain = Plain.new
REXML::Parsers::StreamParser.new(File.read(ARGV.fetch(0), encoding: "UTF-8"), plain).parse
$stdout.binmode
$stdout.write(Marshal.dump(plain.root))
