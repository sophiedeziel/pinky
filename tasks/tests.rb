# frozen_string_literal: true

require "etc"
require "open3"
require "rbconfig"
require "shellwords"

# Runs each test file in a process of its own, as many at once as there are cores. In one shared process, what the earlier
# tests leave in memory makes each later proof slower.
#
# A file passes only when its process ends well after Minitest's summary, with at least one test run. So a file that
# doesn't load, that is killed or that exits halfway fails.
class Tests
  COUNTS = %w[runs assertions failures errors skips].freeze
  SUMMARY = /^#{COUNTS.map { |name| "(\\d+) #{name}" }.join(", ")}/
  FAILED = /^ +\d+\) (?:Failure|Error):\n(\S+#\S+?)(?: \[|:$)/
  # So that the end of the output fits in the last 25 lines.
  LISTED = 10

  Result = Data.define(:library, :file, :command, :output, :status, :seconds) do
    # Minitest's five numbers, or nil when it didn't get to its summary.
    def counts = output.scan(SUMMARY).last&.map(&:to_i)
    def passed? = status.success? && !counts.nil? && counts.first.positive?

    def problem
      return "didn't finish its tests (#{status.to_s.sub(/\Apid \d+ /, "")})" unless counts
      return "ran no test" if counts.first.zero?

      names = output.scan(FAILED).flatten
      return "ended badly after its tests (#{status.to_s.sub(/\Apid \d+ /, "")})" if names.empty?

      [*names.first(3), *("and #{names.size - 3} more" if names.size > 3)].join(", ")
    end
  end

  # SEED sets the order of the tests, and TEST picks the files, as with Rake's own task. For one test, run the command that
  # a failure prints, with `--name`.
  def initialize(*libraries)
    @libraries = libraries
    @seed = Integer(ENV["SEED"] || rand(0xFFFF))
  end

  def run
    files = @libraries.flat_map { |library| files_of(library).map { |file| [library, file] } }
    abort "No test file found." if files.empty?

    puts "#{files.size} test files, #{Etc.nprocessors} at once, with SEED=#{@seed}"
    results = run_all(files)
    failed = results.reject(&:passed?).sort_by(&:file)
    failed.each { |result| puts "", "---- #{result.file}", result.output }
    puts "", *list(failed), *@libraries.filter_map { |library| summary(library, results) }
    exit 1 if failed.any?
  end

  private

  def files_of(library)
    files = Dir["#{library}/test/**/*_test.rb"]
    ENV["TEST"] ? files & Dir[ENV["TEST"]] : files
  end

  # The slowest first, since one started last would run alone at the end: the prover's, then the longest files.
  def run_all(files)
    queue = Queue.new
    files.sort_by { |_, file| [file.include?("/prover/") ? 0 : 1, -File.size(file)] }.each { |file| queue << file }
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
    arguments = ["-w", "-I#{library}/lib", "-I#{library}/test", file, "--seed", @seed.to_s]
    start = now
    output, status = Open3.capture2e(RbConfig.ruby, *arguments)
    Result.new(library:, file:, command: "bundle exec ruby #{arguments.shelljoin}", output: output.scrub, status:, seconds: now - start)
  end

  # Ruby's warnings are shown for a file that passes too.
  def report(result)
    warnings = result.passed? ? result.output.lines.grep(/warning: /) : []
    $stdout.write(format("%-6s %5.1f s  %s\n", result.passed? ? "ok" : "FAILED", result.seconds, result.file), *warnings)
  end

  def list(failed)
    lines = failed.first(LISTED).flat_map { |result| ["FAILED #{result.file}: #{result.problem}", "  #{result.command}"] }
    failed.size > LISTED ? [*lines, "Failed files not listed here, but shown above: #{failed.size - LISTED}"] : lines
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
