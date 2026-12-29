# frozen_string_literal: true

# ruby tasks/alone.rb LIBRARY: loads one library with only the gems that its gemspec declares, as in an app that installs it
# alone (RFC 0005, #35). In this repository's bundle each library sees the gems of all the others, so its tests pass
# whatever it forgot to declare.
#
# It loads every file of the library, then runs each `require "name"` in them, also one inside a method or a script. It
# can't see a name made at run time, nor a gem's constant that a method uses when no file requires the gem.
require "bundler"

library = ARGV.fetch(0)
Dir.chdir(File.expand_path("..", __dir__))
unless Bundler.definition.groups.include?(library.to_sym)
  abort "The Gemfile has no group #{library}.\nNext: write its line as gem \"#{library}\", path: \"#{library}\", group: \"#{library}\"."
end
Bundler.setup(library.to_sym)

# A gem that a library does without: `pnk export` tells the app to add pinky-tla.
OPTIONAL = { "pinky-cli" => ["pinky-tla"] }.freeze

# For a gem that Ruby still ships but soon won't, such as irb, Ruby only warns.
Warning.singleton_class.prepend(Module.new do
  def warn(message, ...) = message.include?("part of the default gems") ? raise(LoadError, message[/warning: (.*)/, 1]) : super
end)

# Each name that the file requires, with its place.
def required(file)
  parsed = Prism.parse_file(file)
  abort "#{file} can't be read: #{parsed.errors.first.message}" if parsed.failure?

  nodes = [parsed.value]
  nodes.each { |node| nodes.concat(node.compact_child_nodes) }
  calls = nodes.grep(Prism::CallNode).select { |node| %i[require require_relative].include?(node.name) }
  calls.filter_map do |call|
    name = call.arguments&.arguments&.first
    next unless name.is_a?(Prism::StringNode)

    path = call.name == :require ? name.unescaped : File.expand_path(name.unescaped, File.dirname(file))
    [path, "#{file}:#{call.location.start_line}"]
  end
end

files = Dir["#{library}/{exe,lib,libexec}/**/*"].sort.select { |file| File.file?(file) && (file.end_with?(".rb") || File.read(file, 2) == "#!") }
problems = []
try = lambda do |name, place|
  require name
rescue LoadError, NameError => e
  problems << "#{place}: #{e.message.lines.first.strip}"
end

try.call(library, "#{library}.gemspec")
files.grep(%r{/lib/}).each { |file| try.call(File.expand_path(file), file) } if problems.empty?

require "prism" # Not before: a file that forgot to require it has to fail.
names = files.flat_map { |file| required(file) }.reject { |name, _| OPTIONAL.fetch(library, []).include?(name) }
names.each do |name, place|
  outside = name.start_with?("/") && !name.start_with?("#{Dir.pwd}/#{library}/")
  outside ? problems << "#{place}: #{name} is in another library" : (try.call(name, place) unless name.start_with?("/"))
end

if problems.any?
  abort "#{library} needs more than its gemspec declares:\n  #{problems.uniq.join("\n  ")}\n" \
        "Next: declare the gem in #{library}/#{library}.gemspec, then run bundle install. Or take out what needs it."
end
puts "#{library}: loads with only the gems that its gemspec declares."
