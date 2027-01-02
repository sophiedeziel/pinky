# frozen_string_literal: true

# ruby tasks/alone.rb LIBRARY: loads one library with only the gems that its gemspec declares, as in an app that installs it
# alone (RFC 0005, #35). In this repository's bundle each library sees the gems of all the others, so its tests pass
# whatever it forgot to declare.
#
# It loads every file of the library, then requires each name that they require, load or leave to autoload, also inside a
# method, in a script, or with a rescue. What it can't see:
# - a name made at run time;
# - a gem's constant that a method uses, when no file requires the gem;
# - a declared version that is too old for the code;
# - a gem that Ruby installs by default, such as json. Ruby warns only of one that a coming version leaves out, so which
#   ones are seen depends on the Ruby that runs this: irb, ostruct and logger are on 3.4, and not on 3.3;
# - pinky-tla anywhere in the file of `pnk export`, and in that of pnk check's comparison with a spec, which do without it.
require "bundler"

library = ARGV.fetch(0)
shipped = Gem::Specification.select(&:default_gem?).map(&:name) # Before Bundler hides them.
Dir.chdir(File.expand_path("..", __dir__))
unless Bundler.definition.groups.include?(library.to_sym)
  abort "The Gemfile has no group #{library}.\nNext: write its line as gem \"#{library}\", path: \"#{library}\", group: \"#{library}\"."
end
Bundler.setup(library.to_sym)
bundled = Bundler.definition.specs_for([library.to_sym]).map(&:name)

# A gem that a file does without: `pnk export`, `pnk check` of an app with a spec and `pnk diff --ratchet` of a defining
# change tell the app to add pinky-tla.
OPTIONAL = { "pinky-cli/lib/pinky/internal/cli/export.rb" => ["pinky-tla"],
             "pinky-cli/lib/pinky/internal/cli/check/conformance.rb" => ["pinky-tla", "pinky/internal/tla/conformance/progress"],
             "pinky-cli/lib/pinky/internal/cli/diff.rb" => ["pinky-tla"] }.freeze

problems = []
at = nil
# For a gem that Ruby still ships but soon won't, such as irb, Ruby only warns, and once. Noted, since code can rescue an error.
Warning.singleton_class.prepend(Module.new do
  define_method(:warn) do |message, **options|
    message.include?("part of the default gems") ? problems << "#{at}: #{message[/warning: (.*)/, 1]}" : super(message, **options)
  end
end)

# Each name that the file requires, loads or leaves to autoload, with its place.
def required(file)
  parsed = Prism.parse_file(file)
  abort "#{file} can't be read: #{parsed.errors.first.message}" if parsed.failure?

  nodes = [parsed.value]
  nodes.each { |node| nodes.concat(node.compact_child_nodes) }
  calls = nodes.grep(Prism::CallNode).select { |node| %i[require require_relative load autoload].include?(node.name) }
  calls.filter_map do |call|
    name = call.arguments&.arguments.to_a[call.name == :autoload ? 1 : 0]
    next if !name.is_a?(Prism::StringNode) || OPTIONAL.fetch(file, []).include?(name.unescaped)

    path = call.name != :require_relative ? name.unescaped : File.expand_path(name.unescaped, File.dirname(file))
    [path, "#{file}:#{call.location.start_line}"]
  end
end

files = Dir["#{library}/{exe,lib,libexec}/**/*"].sort.select { |file| File.file?(file) && (file.end_with?(".rb") || File.read(file, 2) == "#!") }
try = lambda do |name, place|
  at = place
  require name
rescue LoadError, NameError => e
  problems << "#{place}: #{e.message.lines.first.strip}"
end

try.call(library, "#{library}.gemspec")
files.grep(%r{/lib/}).each { |file| try.call(File.expand_path(file), file) } if problems.empty?

require "prism" # Not before: a file that forgot to require it has to fail.
# A gem can be active already, from before Bundler.setup: Bundler loads some itself, such as pathname, and a gemspec loads
# version.rb. One that Ruby ships counts only when the library's bundle has it. Otherwise a newer pathname, installed on the
# machine, would fail a library that is right.
declared = [library, *Gem.loaded_specs.fetch(library).runtime_dependencies.map(&:name)]
files.flat_map { |file| required(file) }.each do |name, place|
  next problems << "#{place}: #{name} is in another library" if name.start_with?("/") && !"#{name}/".start_with?("#{Dir.pwd}/#{library}/")

  try.call(name, place)
  owner = Gem.loaded_specs.values.find { |gem| !gem.default_gem? && gem.contains_requirable_file?(name) }&.name
  next if owner.nil? || declared.include?(owner) || (shipped.include?(owner) && !bundled.include?(owner))

  problems << "#{place}: #{name} is in the gem #{owner}, which #{library}.gemspec doesn't declare"
end

if problems.any?
  abort "#{library} needs more than its gemspec declares:\n  #{problems.uniq.join("\n  ")}\n" \
        "Next: declare the gem in #{library}/#{library}.gemspec, then run bundle install. Or take out what needs it."
end
puts "#{library}: loads with only the gems that its gemspec declares."
