# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require "pinky-cli"
require_relative "../../pinky-core/test/support/plain_ruby"

# The files that `pnk check` writes in contracts/ (#29; RFC 0008, RFC 0022).
class ContractFilesTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  RUBY = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib"].freeze
  Contract = Pinky::Internal::Contract
  FILE = "contracts/passes.json"
  MODULE = "app/passes.rb"
  USE = "app/passes/operations/use_rides.rb"

  # The app that `pnk new` creates.
  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk-contracts"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/template/.", @folder)
  end

  def teardown = FileUtils.remove_entry(@folder)

  def check(expected, *arguments, env: {})
    out, status = Open3.capture2e({ **PlainRuby::ENVIRONMENT, "HOME" => @folder, **env }, *RUBY, "#{ROOT}/pinky-cli/exe/pnk", "check", *arguments, chdir: @folder)
    assert_equal expected, status.exitstatus, out
    out
  end

  def path(file) = File.join(@folder, file)
  def read(file) = File.binread(path(file))

  def write(file, text)
    FileUtils.mkdir_p(File.dirname(path(file)))
    File.write(path(file), text)
  end

  def change(file, from, to)
    text = File.read(path(file))
    assert_includes text, from
    write(file, text.sub(from) { to })
  end

  def constants = Contract.read(read(FILE), "Passes").constants.to_h { |one| [one.name, one.value] }

  # A second module that nothing links to the first.
  def cards(name = "Cards")
    write("app/cards.rb", "module #{name}\n  extend Pinky::BoundedContext\n  exposes :make\nend\n")
    write("app/cards/events.rb", "module #{name}\n  class Made < Pinky::Event; end\nend\n")
    write("app/cards/aggregates/card.rb", "module #{name}\n  class Card < Pinky::Aggregate\n    evolve { creates(Made) { new } }\n  end\nend\n")
    write("app/cards/operations/make.rb", "module #{name}\n  class Make < Pinky::Operation\n    creates Card\n    emits Made\n    def decide(_input) = [Made.new]\n  end\nend\n")
  end

  # The example of RFC 0022.
  def test_a_value_is_recorded_only_when_the_code_writes_it_out
    change(MODULE, ":show_pass\n", <<~RUBY)
      :show_pass
        MOST_RIDES = 100
        MOST_GROUP_RIDES = MOST_RIDES * 10
        HELP_EMAIL = ENV.fetch("HELP_EMAIL", "help@ferry.example")
    RUBY
    check(0)
    before = read(FILE)
    assert_equal({ "HELP_EMAIL" => "not written out in the code", "MOST_GROUP_RIDES" => "1000", "MOST_RIDES" => "100" }, constants)

    refute_match(/contracts/, check(0, env: { "HELP_EMAIL" => "boss@ferry.example" }))
    assert_equal before, read(FILE)
    change(MODULE, "MOST_RIDES = 100", "MOST_RIDES = 120")
    assert_match(%r{^The check passed\. Updated contracts/passes\.json\. Review what changed there, and commit contracts/ with your code\.$}, check(0))
    assert_equal %w[1200 120], constants.values_at("MOST_GROUP_RIDES", "MOST_RIDES")
  end

  def test_a_file_that_has_not_changed_is_not_written_again
    check(0)
    long_ago = Time.at(0)
    File.utime(long_ago, long_ago, path(FILE))

    refute_match(/contracts/, check(0))
    assert_equal long_ago, File.mtime(path(FILE))
    assert_equal ["passes.json"], Dir.children(path("contracts"))
  end

  # A problem, a file read during the check, and signatures out of date.
  def test_a_check_that_does_not_pass_writes_and_removes_nothing
    cards
    check(0)
    before = [read(FILE), read("contracts/cards.json")]
    FileUtils.rm_r([path("app/cards"), path("app/cards.rb")])
    whole = File.read(path(USE))
    change(USE, "input.rides <= pass.rides_left", "input.rides <= pass.rides_left + 1")
    refute_match(/contracts/, check(1))
    write(USE, whole)
    write("late.rb", "LATE = 1\n")
    change(USE, "input.rides <= pass.rides_left", "(require File.join(#{@folder.dump}, \"late.rb\")) || input.rides <= pass.rides_left")
    refute_match(/contracts/, check(2))
    write(USE, whole)
    assert_match(/signatures didn't match/, check(1))
    assert_equal before, [read(FILE), read("contracts/cards.json")]

    # With the signatures up to date, it passes: the module that is gone takes its file with it.
    assert_match(%r{Removed contracts/cards\.json, since its module is gone\.}, check(0))
    assert_equal ["passes.json"], Dir.children(path("contracts"))
  end

  def test_a_check_of_one_module_writes_its_file_and_removes_none
    cards
    said = check(0, "Passes")
    assert_match(/The contract and the signatures of Cards weren't compared with the code: pnk check without a name does that\.$/, said)
    assert_equal ["passes.json"], Dir.children(path("contracts"))
    refute_match(/compared/, check(0))
    kept = read("contracts/cards.json")
    FileUtils.rm_r([path("app/cards"), path("app/cards.rb"), path("sig/pinky/cards.rbs")])
    check(0, "Passes")
    assert_equal kept, read("contracts/cards.json")
  end

  # Before the search: nothing of a report is printed.
  def test_what_is_not_a_contract_stops_the_check_and_is_left_as_it_is
    check(0)
    contract = read(FILE)
    { "contracts/notes.json" => "{}", "contracts/deep/other.json" => "[1]\n", FILE => "not JSON",
      "contracts/gone.json" => contract.sub('"module": "Passes"', '"module": "Gone"').sub('"format": 2', '"format": 99'),
      "contracts/copy.json" => contract }.each do |file, text|
      write(file, text)
      said = check(2)
      refute_match(/Searched/, said)
      assert_match(/\nNext: /, said)
      assert_equal text, read(file)
      file == FILE ? write(FILE, contract) : FileUtils.rm(path(file))
    end
    # What isn't .json is a person's own.
    write("contracts/README.md", "ours")
    check(0)
    assert_equal "ours", read("contracts/README.md")
  end

  # As after a merge that both sides changed the file in.
  def test_a_file_with_merge_marks_is_said_with_what_to_do
    check(0)
    ours = read(FILE)
    write(FILE, ours.sub("  \"calls\"", "<<<<<<< HEAD\n  \"calls\""))
    assert_match(%r{\Acontracts/passes\.json has the marks of a merge conflict\.\nNext: take the file from the commit}, check(2))
    write(FILE, ours)
    refute_match(/contracts/, check(0))
  end

  # printfarm, on #298: every constant of the file lost its value, with exit code 0.
  def test_source_that_changes_during_the_check_gives_no_contract
    change(MODULE, ":show_pass\n", ":show_pass\n  MOST_RIDES = 100\n")
    # The app's own code makes the edit, so that it is during the check.
    change(USE, "input.rides <= pass.rides_left", '($done ||= ENV["EDIT"] ? File.write(ENV["EDIT"], "# new\\n#{File.read(ENV["FROM"])}") : 1) && input.rides <= pass.rides_left')
    check(0)
    before = read(FILE)
    ["app/passes.rb", "app/passes/later.rb"].each do |file|
      said = check(2, env: { "EDIT" => file, "FROM" => MODULE })
      assert_match(%r{^Every rule passes, but the contract files in contracts/ can't be written: #{file} changed while this check ran, .*\.\nNext: run pnk check again}, said)
      assert_equal before, read(FILE)
    end
    FileUtils.rm(path("app/passes/later.rb"))
    # What it says to do.
    check(0)
    assert_equal "100", constants.fetch("MOST_RIDES")
  end

  def test_nothing_is_written_through_a_link
    Dir.mktmpdir do |other|
      File.symlink(other, path("contracts"))
      assert_match(/\Acontracts is a link, .*\nNext: put a folder there/, check(2))
      assert_empty Dir.children(other)
      File.delete(path("contracts"))
      check(0)
      FileUtils.mv(path(FILE), "#{other}/theirs.json")
      File.symlink("#{other}/theirs.json", path(FILE))
      before = File.binread("#{other}/theirs.json")
      assert_match(%r{\Acontracts/passes\.json isn't a contract that Pinky wrote}, check(2))
      assert_equal before, File.binread("#{other}/theirs.json")
    end
  end

  # What a limit no longer allows is remembered from the file there is (RFC 0016, "The ratchet").
  def test_the_values_that_were_tried_are_remembered
    change(USE, "min: 1", "min: 1, max: 9")
    check(0)
    change(USE, "max: 9", "max: 5")
    check(0)
    rides = -> { Contract.read(read(FILE), "Passes").calls.find { |call| call.name == "use_rides" }.inputs.find { |input| input.name == "rides" } }
    assert_equal [5, [8, 9]], [rides.call.max, rides.call.not_allowed]

    # Until a lose: in pinky.yml lets one go, and only that one.
    write("pinky.yml", "ratchet:\n  Passes:\n    tried_values:\n      - { input: use_rides.rides, lose: [9], because: \"no group is that large\" }\n")
    check(0)
    assert_equal [8], rides.call.not_allowed
  end

  # A search that stopped is never recorded as one that finished (RFC 0012).
  def test_a_search_that_stopped_early_is_not_recorded_as_exhausted
    write("pinky.yml", "search:\n  states: 3\n")
    check(0)
    search = Contract.read(read(FILE), "Passes").search

    assert_equal [3, false], [search.states, search.exhausted]
    assert_operator search.steps_covered, :<, search.steps
  end

  # Every check reads the files before it runs, so one that can't be read would stop them all. A search that left inputs out
  # and covered every step is such a one, until the file has a place for what was left out (RFC 0023, #233).
  def test_a_contract_that_could_not_be_read_back_is_not_written
    write("contracts/keep.txt", "")
    out, status = Open3.capture2e(PlainRuby::ENVIRONMENT, *RUBY, "-e", <<~'RUBY', chdir: @folder)
      require "pinky-cli"
      require "pinky/internal/proof"
      require "./app.rb"
      internal = Pinky::Internal
      proof = internal::Proof.run(Passes, bounds: internal::Search::BOUNDS.with(steps: 2))
      levels = proof.levels.with(search: proof.levels.search.with(covered: 1))
      check = internal::Contract::Check.new(modules: [Passes], search: proof.search.with(steps_covered: 1), proof: proof.with(levels:))
      begin
        internal::Contract::Files.new(Dir.pwd).update([check], [Passes], whole: true)
      rescue ArgumentError => e
        puts e.message
      end
    RUBY

    assert status.success?, out
    assert_match(/\Athe contract of Passes would be one that Pinky can't read back .*\nNext: /, out)
    assert_equal ["keep.txt"], Dir.children(path("contracts"))
  end

  def test_two_modules_that_would_share_a_file_are_refused_before_the_search
    files = Pinky::Internal::ModuleFiles.new(@folder, "contracts", ".json")
    named = ->(name) { Module.new { define_singleton_method(:name) { name } } }

    assert_equal %w[contracts/pdf_export.json contracts/harbour/crossings.json contracts/harbour_crossings.json],
                 %w[PDFExport Harbour::Crossings HarbourCrossings].map { |name| files.path(name) }
    error = assert_raises(ArgumentError) { files.check_names([named["PDFExport"], named["PdfExport"]]) }
    assert_match(%r{PDFExport and PdfExport would have the same file, contracts/pdf_export\.json\.\nNext: rename one}, error.message)
  end

  # Too many constants, each naming the one before, for Ruby's stack: no answer, and no crash. The one that is listed first
  # names the last, so the whole chain is read at once.
  def test_a_chain_of_constants_too_long_to_follow_gives_no_answer
    change(MODULE, ":show_pass\n", ":show_pass\n  FIRST = 0\n  remove_const(:FIRST)\n  X0 = 1\n#{(1..5_000).map { |at| "  X#{at} = X#{at - 1} + 1\n" }.join}  FIRST = X5000\n")

    assert_match(%r{^Every rule passes, but the contract files in contracts/ can't be written: stack level too deep\.\nNext: }, check(2))
    refute_path_exists path(FILE)
  end

  # A file of a module that is gone stayed there, and the check passed (#351). root can read every folder, so it finds both files.
  def test_a_folder_that_cannot_be_read_is_no_answer
    check(0)
    write("contracts/gone/old.json", read(FILE).sub('"module": "Passes"', '"module": "Gone::Old"'))
    write("sig/pinky/gone/old.rbs", read("sig/pinky/passes.rbs"))
    files = -> { Dir.glob("{contracts,sig}/**/*", base: @folder).sort }
    before = files.call
    unless Process.uid.zero?
      inside = %w[contracts/gone contracts sig/pinky/gone sig/pinky].product([0o000, 0o444, 0o111])
      # sig/ only has to be opened, since nothing in it is listed (chirp, on #377).
      [*inside, ["sig", 0o000], ["sig", 0o666]].each do |folder, mode|
        File.chmod(mode, path(folder))
        assert_match(/\AThe folder #{folder} can't be read, so what is in it can't be compared\.\nNext: give yourself the right to read it and to open it, for example with chmod u\+rx, then run this again\.\n\z/, check(2))
      ensure
        File.chmod(0o755, path(folder))
      end
      assert_equal before, files.call
    end
    # What it says to do: then the check finds the old signature. It does with a sig/ that can't be listed too, and then passes.
    [0o111, 0o333].each do |mode|
      write("sig/pinky/gone/old.rbs", read("sig/pinky/passes.rbs"))
      File.chmod(mode, path("sig"))
      assert_match(%r{sig/pinky/gone/old\.rbs}, check(1))
      check(0)
    ensure
      File.chmod(0o755, path("sig"))
    end
  end

  # As when the folder turns read-only once the texts are beside their places (#336). The first error stays the main one.
  def test_a_text_that_stays_beside_its_place_is_named
    { "contracts" => ["contract files", FILE], "sig/pinky" => ["signatures", "sig/pinky/passes.rbs"] }.each do |folder, (what, file)|
      # Not by the folder's rights, which don't stop root.
      naming = "File.singleton_class.prepend(Module.new do\n" \
               "  def rename(from, to) = to.end_with?(#{file.dump}) ? raise(Errno::EACCES, 'the first error') : super\n" \
               "  def delete(*files) = files.any? { |one| one.include?(#{"#{file}.".dump}) } ? raise(Errno::EACCES, 'the second') : super\n" \
               "end)\n"
      out, status = Open3.capture2e({ **PlainRuby::ENVIRONMENT, "HOME" => @folder }, *RUBY, "-e", "#{naming}ARGV.replace(['check'])\nload #{"#{ROOT}/pinky-cli/exe/pnk".dump}", chdir: @folder)
      stayed = Dir.children(path(folder)).grep(/\.new\z/).map { |name| "#{folder}/#{name}" }

      assert_equal [2, 1], [status.exitstatus, stayed.size], out
      assert_includes out, "Every rule passes, but the #{what} in #{folder}/ can't be written: Permission denied - the first error. This run couldn't remove #{stayed.first}: remove it by hand.\nNext: correct that, then run pnk check again."
      # What it says to do.
      File.delete(path(stayed.first))
      check(0)
      assert_empty Dir.glob("{contracts,sig}/**/*.new", base: @folder)
      FileUtils.rm_r([path("contracts"), path("sig")])
    end
  end

  # The signatures were written before that, and the report still says so.
  def test_a_contract_that_cannot_be_written_gives_no_answer
    write("contracts", "a file, where the folder goes")
    said = check(2)

    assert_match(%r{^The check has no answer\. Created sig/pinky/passes\.rbs}, said)
    assert_match(%r{^Every rule passes, but the contract files in contracts/ can't be written: .*\nNext: }, said)
    assert_equal "a file, where the folder goes", read("contracts")
  end
end
