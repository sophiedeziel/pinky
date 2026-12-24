# frozen_string_literal: true

# One target per library: a top-level folder with a gemspec of the same name (RFC 0005). `rake types` runs this.
Dir["*/*.gemspec"].sort.each do |gemspec|
  name = File.dirname(gemspec)
  # The libraries here that it depends on, whose signatures its own refer to.
  needed = Gem::Specification.load(gemspec).runtime_dependencies.map(&:name).select { |library| File.directory?(library) }

  target name.to_sym do
    signature(*[name, *needed].map { |library| "#{library}/sig" })
    check "#{name}/lib"
    # The prover (#24) gets its signatures in a pull request of its own. `rake types` says that these files wait.
    ignore "pinky-core/lib/pinky/internal/prover.rb", "pinky-core/lib/pinky/internal/prover/"

    library "did_you_mean", "securerandom", "fileutils"
    # The strictest preset only informs about code that Steep couldn't read or crashed on, which would look like a pass.
    ruby = Steep::Diagnostic::Ruby
    unread = [ruby::UnexpectedError, ruby::SyntaxError, ruby::UnsupportedSyntax].to_h { |problem| [problem, :error] }
    configure_code_diagnostics(ruby.strict.merge(unread))
  end
end
