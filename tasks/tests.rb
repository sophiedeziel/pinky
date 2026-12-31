# frozen_string_literal: true

require "etc"
require "open3"
require "prism"
require "rbconfig"
require "shellwords"

# Runs each test file in a process of its own, as many at once as there are cores. In one shared process, what the earlier
# tests leave in memory makes each later proof slower.
#
# A file passes only when its process ends well, after a summary from Minitest with at least one test and nothing failed. So
# a file that doesn't load, that is killed or that exits halfway fails (WholeFile).
class Tests
  COUNTS = %w[runs assertions failures errors skips].freeze
  SUMMARY = /^#{COUNTS.map { |name| "(\\d+) #{name}" }.join(", ")}/
  FAILED = /^ +\d+\) (?:Failure|Error):\n(\S+#\S+?)(?: \[|:$)/
  # The files that take longest, first. A name that is missing or out of date only costs time.
  SLOWEST = %w[
    export_connected export_edited_numbers export_edited_rules export_edited_parts export_edited_files
    export_other_spec_tla export_other_spec_cfg export_other_spec_requirements export_other_spec_rules
    check contract export_values export_tried export export_not_followed levels_in_time explain contract_unsteady reader levels proof tlc
    load_app pnk loaded_during_check unknown_argument unknown_argument_in_a_collection text_translation
    proof_of_texts signatures reader_names exploration translation_with_a_known_value translation
  ].freeze
  # What each test file loads first, from tasks/.
  LOADED = %w[whole_file unbundled].freeze
  SKIPPED = /^ +\d+\) Skipped:\n\S+#\S+ \[.*\]:\n(.*)/
  # So that the end of the output fits in the last 25 lines, which is all that some see of it.
  LISTED = 8
  LISTED_SKIPS = 3

  Result = Data.define(:library, :file, :command, :output, :status, :seconds) do
    # Minitest's five numbers, or nil when it didn't get to its summary.
    def counts = output.scan(SUMMARY).last&.map(&:to_i)
    # The exit code isn't enough: a test file can set its own once the tests are done.
    def passed? = status.success? && !interrupted? && !counts.nil? && counts.first.positive? && counts[2, 2].sum.zero?
    # Minitest then drops the tests that are left, and still prints its summary.
    def interrupted? = output.include?("Interrupted. Exiting...")

    def skipped = counts&.last.to_i
    # Why, in the tests' own words.
    def reasons = output.scan(SKIPPED).flatten.uniq

    def problem
      return "didn't finish its tests (#{status.to_s.sub(/\Apid \d+ /, "")})" unless counts
      return "was interrupted during its tests" if interrupted?
      return "ran no test" if counts.first.zero?

      names = output.scan(FAILED).flatten
      return "ended badly after its tests (#{status.to_s.sub(/\Apid \d+ /, "")})" if names.empty?

      [*names.first(3), *("and #{names.size - 3} more" if names.size > 3)].join(", ")
    end
  end

  # The calls whose block is a body of its own, which a `return` ends.
  BODIES = %i[define_method define_singleton_method lambda].freeze

  # What Rake's own task reads as options for Minitest.
  OPTIONS = %w[TESTOPTS TESTOPT TEST_OPTS TEST_OPT].freeze

  # SEED sets the order of the tests, and TEST picks the files, as with Rake's own task.
  def initialize(*libraries)
    @libraries = libraries
    @seed = Integer(ENV["SEED"] || rand(0xFFFF))
  end

  def run
    given = OPTIONS.find { |name| !ENV[name].to_s.strip.empty? }
    abort "#{given} isn't read here.\nNext: set SEED=n for the order, or run one file with --name, as in #{command("LIBRARY", "FILE")} --name NAME." if given

    files = picked(@libraries.flat_map { |library| Dir["#{library}/test/**/*_test.rb"].map { |file| [library, file] } })
    abort "No test file found." if files.empty?

    cut = files.map(&:last).select { |file| ends_early?(file) }
    abort "Ruby may not read these test files to their end:\n  #{cut.join("\n  ")}\nNext: take out the __END__, the return outside a method, or the raw ^D, ^Z or NUL character (write \\x04, \\x1a or \\0)." if cut.any?

    $stdout.sync = true # Each file's line at once, on a pipe too.
    puts "#{files.size} test files, #{Etc.nprocessors} at once, with SEED=#{@seed}"
    results = run_all(files)
    failed = results.reject(&:passed?).sort_by(&:file)
    failed.each { |result| puts "", "---- #{result.file}", result.output }
    puts "", *list(failed), *not_run(results), *@libraries.filter_map { |library| summary(library, results) }
    exit 1 if failed.any?
  end

  private

  # Those that TEST names: paths or patterns, with commas between them.
  def picked(files)
    return files unless ENV["TEST"]

    ENV["TEST"].split(/,(?![^{]*\})/).flat_map do |pattern|
      paths = Dir[pattern].map { |path| File.realpath(path) }
      found = files.select { |_, file| paths.include?(File.realpath(file)) }
      found.empty? ? abort("No test file found for TEST=#{pattern}.") : found
    end.uniq
  end

  # Whether a file has an __END__, or a `return` outside any method. The tests after it would never be defined, and nothing
  # would say so. A `return` in a block ends the file too, unless the block is a method's or a lambda's body. So does a raw
  # ^D, ^Z or NUL, outside a string or a comment: Prism doesn't tell, so the file has none at all.
  def ends_early?(file)
    return true if File.binread(file).match?(/[\x00\x04\x1a]/n)

    parsed = Prism.parse_file(file)
    return true if parsed.data_loc

    nodes = [parsed.value]
    while (node = nodes.pop)
      case node
      when Prism::ReturnNode then return true
      when Prism::DefNode, Prism::LambdaNode then next
      when Prism::CallNode then next if BODIES.include?(node.name) && node.block
      end
      nodes.concat(node.compact_child_nodes)
    end
    false
  end

  # The slowest first, since one started last would run alone at the end: those of SLOWEST, then the longest files.
  def run_all(files)
    queue = Queue.new
    files.sort_by { |_, file| [SLOWEST.index(File.basename(file, "_test.rb")) || SLOWEST.size, -File.size(file)] }.each { |file| queue << file }
    queue.close
    workers = Array.new(Etc.nprocessors) do
      Thread.new do
        done = []
        while (library, file = queue.pop)
          done << run_file(library, file).tap { |result| report(result) }
        end
        done
      end
    end
    workers.flat_map(&:value)
  end

  def run_file(library, file)
    start = now
    output, status = Open3.capture2e(RbConfig.ruby, *arguments(library, file))
    Result.new(library:, file:, command: command(library, file), output: output.scrub, status:, seconds: now - start)
  end

  def arguments(library, file) = ["-w", "-I#{library}/lib", "-I#{library}/test", *LOADED.map { |one| "-r./tasks/#{one}" }, file, "--seed", @seed.to_s, "--show-skips"]
  def command(library, file) = "bundle exec ruby #{arguments(library, file).shelljoin}"

  # Ruby's warnings are shown for a file that passes too.
  def report(result)
    warnings = result.passed? ? result.output.lines.grep(/warning: /) : []
    $stdout.write(format("%-6s %5.1f s  %s\n", result.passed? ? "ok" : "FAILED", result.seconds, result.file), *warnings)
  end

  def list(failed)
    lines = failed.first(LISTED).flat_map { |result| ["FAILED #{result.file}: #{result.problem}", "  #{result.command}"] }
    failed.size > LISTED ? [*lines, "Failed files not listed here, but shown above: #{failed.size - LISTED}"] : lines
  end

  # A test that was skipped checked nothing, so a run with one never looks like a whole run.
  def not_run(results)
    skipping = results.select { |result| result.skipped.positive? }.sort_by(&:file)
    lines = skipping.first(LISTED_SKIPS).map { |result| "NOT RUN #{result.file}: #{result.skipped} skipped (#{result.reasons.join("; ")[0, 200]})" }
    more = skipping.drop(LISTED_SKIPS)
    more.any? ? [*lines, "NOT RUN in #{more.size} more files: #{more.sum(&:skipped)} skipped"] : lines
  end

  def summary(library, results)
    results = results.select { |result| result.library == library }
    return if results.empty?

    unfinished = results.count { |result| result.counts.nil? }
    totals = results.filter_map(&:counts).reduce([0] * COUNTS.size) { |sum, counts| sum.zip(counts).map(&:sum) }
    "#{library}: #{totals.zip(COUNTS).map { |pair| pair.join(" ") }.join(", ")}#{" (files that didn't finish: #{unfinished})" if unfinished.positive?}"
  end

  def now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
end
