# frozen_string_literal: true

require "pinky/internal/tla/export"
require_relative "programs"

# Small apps, written as text so that a test can plant a mistake in one, and what TLC says of their export.
module Exported
  include Programs

  LIBRARY = File.join(__dir__, "specs/pinky")

  def teardown
    forget
    super
  end

  # Defines the modules of `source`, each one from the start of a line to its `end`, and once more where it is opened again. `changes` are
  # planted: each has to be there.
  def app(source, changes = {})
    forget
    changes.each { |right, wrong| source = source.sub(right) { wrong }.tap { |changed| refute_equal source, changed, "#{right} isn't in the app" } }
    source.scan(/^module (\w+)$.*?^end$/m) { |(name)| @apps |= [name.to_sym] }
    source.scan(/^module .*?^end$/m) do |text|
      file = "app/#{text[/\w+$/].downcase}.rb"
      Object.class_eval("# frozen_string_literal: true\n#{text}", path(file), 0)
    end
    @apps.map { |name| Object.const_get(name) }
  end

  def forget
    @apps.to_a.each { |name| Object.__send__(:remove_const, name) }
    @apps = []
  end

  # The export of the aggregate called `name`, in an app of this source.
  def export(name, source, changes = {}, **)
    modules = app(source, changes)
    home, short = name.split("::")
    TLA::Export.of(Object.const_get(home).const_get(short), modules, folder: @folder, **)
  end

  # The text of one definition, without its comments.
  def definition(export, name)
    text = export.tla[/^#{name}(?:\(|\s==).*?(?=\n\n|\n====)/m] or flunk "#{name} isn't in the spec:\n#{export.tla}"
    text.gsub(/^\s*\\\*.*\n/, "")
  end

  # The values that TLC tries of one input or field.
  def tried(export, name)
    line = export.cfg[/^  #{name} = \{(.*)\}$/, 1] || export.tla[/^#{name}_tried == \{(.*)\}$/, 1] or flunk "no values for #{name}:\n#{export.cfg}"
    line.split(", ").map { |value| Integer(value, exception: false) || value }
  end

  def tools(java) = TLA::Tools.new(java, library: LIBRARY)

  # Pinky reads each of these back, and TLC has an answer about it, whether a rule is broken or not. For a test that looks at
  # the text: a spec that nothing can read would pass it.
  def assert_checked(*exports)
    java = real_java
    exports.each { |export| assert_includes [nil, :invariant], broken(java, export, steps: 2) }
  end

  # What TLC finds in the export, read back by Pinky first. `more` are definitions that end the spec, and each `rules` is one of
  # them for TLC to check. `values` takes the place of constants.
  def broken(java, export, more: "", rules: [], values: {}, steps: nil)
    tla = export.tla.sub(/^====\n\z/) { "#{more}\n====\n" }
    tla = tla.sub(/(?<=TLCGet\("level"\) <= )\d+/, steps.to_s) if steps
    cfg = export.cfg.sub(/^INVARIANTS$/) { "INVARIANTS\n#{rules.map { |rule| "  #{rule}" }.join("\n")}" }
    values.each { |name, value| cfg = cfg.sub(/^  #{name} (?:=|<-) .*$/) { "  #{name} = #{value}" }.tap { |changed| refute_equal cfg, changed, name } }
    spec = write("spec/#{export.name}.tla", tla)
    TLA::Reader.new(java, sany: TLA::SANY.new(java, tools: tools(java))).read(spec)
    TLA::TLC.new(java, tools: tools(java)).check(spec, config: write("spec/#{export.name}.cfg", cfg), timeout: 300).broken
  end
end
