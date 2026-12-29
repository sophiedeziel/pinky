# frozen_string_literal: true

# Reads the XML in the file ARGV[0], and writes it as nested arrays: the name of an element, its text, and its children.
# It runs in a process of its own, because Ruby's XML library refines Integer, and the prover then follows nothing (RFC
# 0016). It isn't in lib/, so that nothing loads it by mistake.
require "rexml/document"

# The XML is SANY's own. These limits are meant for a stranger's, and a long text with many < would reach them.
REXML::Security.entity_expansion_limit = 1 << 40
REXML::Security.entity_expansion_text_limit = 1 << 40

# Not through `elements`, which is an XPath for each one, and takes twice as long.
def plain(element)
  inside = element.children
  [element.name, inside.grep(REXML::Text).map(&:value).join, inside.grep(REXML::Element).map { |child| plain(child) }]
end

$stdout.binmode
$stdout.write(Marshal.dump(plain(REXML::Document.new(File.read(ARGV.fetch(0), encoding: "UTF-8")).root)))
