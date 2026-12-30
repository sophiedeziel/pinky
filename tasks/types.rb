# frozen_string_literal: true

# What `rake types` checks beside Steep: that no signature is left of a method that is gone, for which Steep gives only a
# hint, and that every escape has a reason (RFC 0010). Steep itself fails on a method with no signature.
class Types
  # Where Steep is told to stop checking: `untyped` in a signature, and an assertion or an ignored error in the code.
  ESCAPES = { "sig/**/*.rbs" => /\buntyped\b/, "lib/**/*.rb" => /\b_ = |#: |# @type |steep:ignore/ }.freeze

  def initialize(library)
    @library = library
  end

  def check
    problems = stale + unexplained + not_standard
    abort "#{problems.join("\n")}\nNext: correct the signatures in #{@library}/sig, or write # escape: and the reason." if problems.any?

    puts "#{@library}: #{escapes.size} escapes, each with a reason (#{by_place})."
    puts "This is a floor: what a dynamic call such as send returns is unchecked too, and isn't counted."
  end

  private

  # Each escape as [file, line number, whether a reason is beside it]. The reason is in the comment right above.
  def escapes
    @escapes ||= ESCAPES.flat_map do |files, escape|
      Dir["#{@library}/#{files}"].sort.flat_map { |file| escapes_in(file, escape) }
    end
  end

  def escapes_in(file, escape)
    explained = false
    File.readlines(file).each_with_index.filter_map do |line, i|
      code = file.end_with?(".rbs") ? line.sub(/#.*/, "") : line
      found = code.match?(escape)
      comment = line.lstrip.start_with?("#")
      explained = true if line.include?("# escape: ")
      result = [file, i + 1, explained] if found
      explained = false unless comment
      result
    end
  end

  def by_place
    escapes.group_by { |file, *| file.delete_prefix("#{@library}/")[/\A\w+/] }.map { |place, all| "#{all.size} in #{place}" }.join(", ")
  end

  def unexplained = escapes.reject(&:last).map { |file, line, _| "#{file}:#{line}: an escape with no reason" }

  # rbs collection takes each name in sig/manifest.yaml for a library whose signatures come with rbs. An app that has no other
  # source for one can't load any of ours (#288).
  def not_standard
    require "rbs"
    require "yaml"
    names = YAML.load_file("#{@library}/sig/manifest.yaml").fetch("dependencies").map { |one| one.fetch("name") }
    names.reject { |name| RBS::EnvironmentLoader::DEFAULT_CORE_ROOT.parent.join("stdlib", name).directory? }
         .map { |name| "#{@library}/sig/manifest.yaml: rbs has no signatures of #{name}, so keep what names its types in a folder that starts with _" }
  end

  # Ruby's own classes, whose methods don't count as Pinky's.
  RUBY = [BasicObject, Kernel, Object, Module, Class].freeze

  def stale
    require "rbs"
    $LOAD_PATH.unshift File.expand_path("#{@library}/lib")
    require @library
    # Also what the library doesn't load by itself, such as the prover.
    Dir[File.expand_path("#{@library}/lib/**/*.rb")].sort.each { |file| require file }

    declared.flat_map do |name, methods|
      next ["#{name} has a signature, and no longer exists"] unless Object.const_defined?(name)

      loaded = Object.const_get(name)
      methods.reject { |method| defined_on?(method.start_with?(".") ? loaded.singleton_class : loaded, method[1..]) }
             .map { |method| "#{name}#{method} has a signature, and no longer exists" }
    end
  end

  def defined_on?(owner, method)
    (owner.method_defined?(method) || owner.private_method_defined?(method)) && !RUBY.include?(owner.instance_method(method).owner)
  end

  # The methods of each class in sig/, written "#name" or ".name".
  def declared
    declarations = Dir["#{@library}/sig/**/*.rbs"].sort.flat_map { |file| RBS::Parser.parse_signature(File.read(file)).last }
    found = Hash.new { |all, name| all[name] = [] }
    declarations.each { |declaration| collect(declaration, "", found) }
    found
  end

  def collect(declaration, prefix, found)
    return unless declaration.respond_to?(:members) && !declaration.is_a?(RBS::AST::Declarations::Interface)

    name = "#{prefix}#{declaration.name.to_s.delete_prefix("::")}"
    found[name].concat(declaration.members.filter_map { |member| written(member) })
    declaration.members.each { |member| collect(member, "#{name}::", found) }
  end

  def written(member)
    case member
    when RBS::AST::Members::MethodDefinition, RBS::AST::Members::AttrReader then "#{member.kind == :singleton ? "." : "#"}#{member.name}"
    when RBS::AST::Members::Alias then "#{member.kind == :singleton ? "." : "#"}#{member.new_name}"
    end
  end
end
