# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# `pnk export tla`, run as a person does in a copy of the ferry company's app (RFC 0016, "Exporting a slice", #178). What the
# files say is tested in pinky-tla.
class PnkExportTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = "#{ROOT}/pinky-cli/exe/pnk"
  LIBRARIES = %w[core cli tla].map { |name| "-I#{ROOT}/pinky-#{name}/lib" }.freeze

  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk export"))
    FileUtils.cp_r("#{ROOT}/pinky-cli/test/support/ferry/.", @folder)
  end

  def teardown = FileUtils.remove_entry(@folder)

  def path(file) = File.join(@folder, file)
  def files = Dir.glob("**/*.{tla,cfg}", base: @folder).sort

  def pnk(*arguments, libraries: LIBRARIES, env: {})
    out, err, status = Open3.capture3(env, RbConfig.ruby, *libraries, PNK, *arguments, chdir: @folder)
    [out, err, status.exitstatus]
  end

  # Pinky reads every spec in the folder back, and TLC finds no broken rule in it. The same text is checked once.
  def assert_checked
    require "pinky-tla"
    tla = Pinky::Internal::TLA
    java = begin
      tla::Java.find
    rescue tla::NoAnswer
      skip "it needs a real Java, #{tla::Java::OLDEST} or later: set JAVA_HOME to one"
    end
    tools = tla::Tools.new(java, library: "#{ROOT}/pinky-tla/test/support/specs/pinky")
    specs = files.grep(/\.tla\z/).map { |file| path(file) }
    refute_empty specs
    specs.each do |spec|
      values = spec.sub(/tla\z/, "cfg")
      CHECKED[[File.read(spec), File.read(values)]] ||= begin
        tla::Reader.new(java, sany: tla::SANY.new(java, tools:)).read(spec)
        assert_nil tla::TLC.new(java, tools:).check(spec, config: values, timeout: 300).broken, spec
        true
      end
    end
  end
  CHECKED = {}

  # There is no answer: exit code 2, nothing written, and one last line that says what to do.
  def assert_no_answer(words, *arguments, **)
    before = files
    out, err, code = pnk(*arguments, **)

    assert_equal [2, ""], [code, out]
    assert_match(words, err)
    assert_match(/\nNext: .+\.\n\z/, err)
    assert_equal 1, err.scan("Next: ").size
    assert_equal before, files
    err
  end

  def test_it_writes_the_spec_and_its_values
    out, err, code = pnk("export", "tla", "Crossings::Sailing")

    assert_equal [0, ""], [code, err]
    assert_match(%r{\ACreated spec/Crossings\.tla and spec/Crossings\.cfg\..*\nNext: read spec/Crossings\.tla}, out)
    assert_equal %w[spec/Crossings.cfg spec/Crossings.tla], files
    assert_match(/\A---- MODULE Crossings ----$/, File.read(path("spec/Crossings.tla")))
    assert_match(/^INIT Init\nNEXT Next$/, File.read(path("spec/Crossings.cfg")))
    # Nothing of this machine is in it.
    refute_includes File.read(path("spec/Crossings.tla")), @folder
    assert_checked
  end

  def test_it_never_writes_over_a_spec
    %w[tla cfg].each do |type|
      FileUtils.mkdir_p(path("spec"))
      File.write(path("spec/Crossings.#{type}"), "mine")
      err = assert_no_answer(%r{spec/Crossings\.#{type} exists already}, "export", "tla", "Crossings::Sailing")

      assert_equal "mine", File.read(path("spec/Crossings.#{type}"))
      # Its next step works.
      _, err, code = pnk(*err[/pnk (export .*)\.$/, 1].split)
      assert_equal [0, ""], [code, err]
      assert_includes files, "tmp/spec/Crossings.tla"
      FileUtils.rm_r(path("spec"))
      assert_checked
      FileUtils.rm_r(path("tmp"))
    end
  end

  # Runs `code` once the app's export is made, just before the files are written, and has it in `@folder` as `folder`.
  def meanwhile(code, *arguments)
    probe = path("meanwhile.rb")
    File.write(probe, <<~RUBY)
      require "pinky-tla"
      Pinky::Internal::TLA::Export.singleton_class.prepend(Module.new do
        def of(...) = super.tap { #{code} }
      end)
    RUBY
    pnk(*arguments, libraries: [*LIBRARIES, "-r#{probe}"])
  end

  # What the next step tells a person to remove.
  def removed(err) = err[/^Next: .*/].to_s[/remove (.*?), and/, 1].to_s

  # The export takes a while, and a person can save the spec meanwhile (found by printfarm on #247).
  def test_a_spec_that_is_saved_while_the_export_runs_is_kept
    %w[tla cfg].each do |type|
      theirs = "spec/Passes.#{type}"
      out, err, code = meanwhile("FileUtils.mkdir_p('spec'); File.write('#{theirs}', 'mine')", "export", "tla", "Passes::Pass")

      assert_equal [2, ""], [code, out]
      assert_match(%r{\A#{theirs} exists already, and an export never writes over a spec\.}, err)
      assert_match(/^Next: change that file by hand\. .*--to tmp\/spec\.$/, err)
      assert_equal "", removed(err)
      assert_equal "mine", File.read(path(theirs))
      # Nothing else is left: this run took away the .tla that it had made itself.
      assert_equal [theirs], files
      FileUtils.rm_r(path("spec"))
    end
  end

  # Only what this run made is named, and a file that someone changed since isn't taken away.
  def test_a_spec_that_can_not_be_written_whole_names_only_what_this_run_made
    full = "f = File.method(:open); File.define_singleton_method(:open) { |name, *rest, **more, &block| name.to_s.end_with?('.cfg') ? (%s; raise Errno::ENOSPC) : f.call(name, *rest, **more, &block) }"
    _, err, code = meanwhile(format(full, "nil"), "export", "tla", "Passes::Pass")
    assert_equal 2, code
    assert_match(/\AThe spec can't be written: No space left on device/, err)
    assert_empty files
    assert_equal "", removed(err)

    _, err, code = meanwhile(format(full, "File.write('spec/Passes.tla', 'mine')"), "export", "tla", "Passes::Pass")
    assert_equal 2, code
    assert_equal "mine", File.read(path("spec/Passes.tla"))
    assert_equal "", removed(err)
    assert_match(%r{spec/Passes\.tla was made by this run and is still there: it has changed since, or couldn't be removed}, err)
    FileUtils.rm_r(path("spec"))

    # The same text in a file that someone else made.
    again = "text = File.read('spec/Passes.tla'); File.write('spec/theirs', text); File.rename('spec/theirs', 'spec/Passes.tla')"
    _, err, code = meanwhile(format(full, again), "export", "tla", "Passes::Pass")
    assert_equal 2, code
    assert_equal ["spec/Passes.tla"], files
    assert_match(%r{spec/Passes\.tla was made by this run and is still there}, err)
  end

  def test_the_next_step_names_a_folder_that_is_free
    assert_equal 0, pnk("export", "tla", "Passes::Pass", "--to", "tmp/spec").last
    ["./tmp/spec", "tmp/spec/", "tmp/../tmp/spec", path("tmp/spec")].each do |same|
      assert_no_answer(/ --to tmp\/spec2\.$/, "export", "tla", "Passes::Pass", "--to", same)
    end
    assert_equal 0, pnk("export", "tla", "Passes::Pass", "--to", "tmp/spec2").last
    %w[tmp/spec tmp/spec2].each do |taken|
      err = assert_no_answer(/ --to tmp\/spec3\.$/, "export", "tla", "Passes::Pass", "--to", taken)
      assert_equal 0, pnk(*err[/pnk (export .*)\.$/, 1].split).last
      FileUtils.rm_r(path("tmp/spec3"))
    end
    assert_checked
  end

  # Pinky loads every file under app/, so a spec there would stop the app from loading (found by chirp on #247).
  def test_a_folder_inside_app_is_refused
    FileUtils.mkdir_p(path("tmp"))
    File.symlink(path("app/passes"), path("tmp/link"))
    ["app", "app/passes", "app/new/deep", "./app/", "app/../app/x", "tmp/link", "tmp/link/new", path("app/x"), *("APP/x" if File.exist?(path("APP")))].each do |inside|
      err = assert_no_answer(%r{is inside app/}, "export", "tla", "Passes::Pass", "--to", inside)
      assert_match(%r{^Next: .*pnk export tla Passes::Pass --to tmp/spec\.$}, err, inside)
    end
    refute_path_exists path("app/new")
    # A name that only starts the same is another folder, and the app still loads.
    assert_equal 0, pnk("export", "tla", "Passes::Pass", "--to", "app2/app").last
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    assert_checked
  end

  def test_what_stops_the_export_has_a_next_step
    assert_no_answer(/z3/i, "export", "tla", "Passes::Pass", env: { "PATH" => path("nothing") })
    # Something that isn't Pinky's own message isn't given a next step that it doesn't have.
    out, err, code = meanwhile("raise ArgumentError, 'a mistake of Pinky'", "export", "tla", "Passes::Pass")
    assert_equal ["", 2], [out, code]
    assert_match(/a mistake of Pinky \(ArgumentError\)/, err)
    refute_match(/^Next:/, err)
    assert_empty files
  end

  # Another file that is missing isn't pinky-tla.
  def test_a_missing_file_of_another_gem_is_not_taken_for_pinky_tla
    broken = path("broken")
    FileUtils.mkdir_p(broken)
    File.write("#{broken}/pinky-tla.rb", 'require "not_there"')
    _, err, = pnk("export", "tla", "Passes::Pass", libraries: ["-I#{broken}", *LIBRARIES.first(2)])

    assert_match(/not_there/, err)
    refute_match(/needs the gem pinky-tla/, err)
  end

  # What TLC won't try is said by the command too, as the .cfg does.
  def test_what_is_not_tried_is_listed
    fields = (1..9).map { |at| "field :n#{at}, Integer, min: 1, max: 9" }.join("; ")
    issue = path("app/passes/operations/issue.rb")
    File.write(issue, File.read(issue).sub("field :rides, Integer, min: 1") { |rides| "#{rides}; #{fields}" })
    out, err, code = pnk("export", "tla", "Passes::Pass")

    assert_equal [0, ""], [code, err]
    assert_match(%r{^In spec/Passes\.cfg:$}, out)
    assert_match(/^ +Issue_n1: .*any above 9/, out)
    out[/^In spec.*?(?=^(?:Next|Not followed))/m].lines.drop(1).each { |line| assert_includes File.read(path("spec/Passes.cfg")), line.strip }
    assert_checked
  end

  # A link to nothing is a file that someone put there, in the folder that is asked for and in the one that is suggested.
  def test_a_link_to_nothing_is_not_a_free_place
    %w[spec tmp/spec].each do |folder|
      FileUtils.mkdir_p(path(folder))
      File.symlink(path("nowhere"), path("#{folder}/Passes.tla"))
    end

    assert_no_answer(%r{\Aspec/Passes\.tla exists already, without .* --to tmp/spec2\.$}m, "export", "tla", "Passes::Pass")
    assert File.symlink?(path("spec/Passes.tla"))
    refute_path_exists path("nowhere")
  end

  # Someone empties or cuts the .tla before the .cfg fails (found by printfarm on #247).
  def test_a_spec_that_was_cut_short_since_is_left_and_named
    full = "f = File.method(:open); File.define_singleton_method(:open) { |name, *rest, **more, &block| name.to_s.end_with?('.cfg') ? (File.truncate('spec/Passes.tla', %d); raise Errno::ENOSPC) : f.call(name, *rest, **more, &block) }"
    [0, 20].each do |size|
      _, err, code = meanwhile(format(full, size), "export", "tla", "Passes::Pass")

      assert_equal 2, code
      assert_equal ["spec/Passes.tla"], files
      assert_equal size, File.size(path("spec/Passes.tla"))
      assert_match(%r{spec/Passes\.tla was made by this run and is still there}, err)
      FileUtils.rm_r(path("spec"))
    end
  end

  # A disk that fills up while the .tla is written leaves a part of it, which is this run's own.
  def test_a_part_of_a_spec_that_this_run_wrote_is_removed
    part = "File.prepend(Module.new { def write(text) = path.end_with?('.tla') ? (super(text[0, 20]); flush; raise Errno::ENOSPC) : super })"
    _, err, code = meanwhile(part, "export", "tla", "Passes::Pass")

    assert_equal 2, code
    assert_match(/No space left on device/, err)
    refute_match(/still there/, err)
    assert_empty files
  end

  def test_a_folder_that_turns_read_only_does_not_say_that_the_spec_changed
    skip "root can write anywhere" if Process.uid.zero?
    _, err, code = meanwhile("o = File.method(:open); File.define_singleton_method(:open) { |name, *rest, **more, &block| File.chmod(0o555, 'spec') if name.to_s.end_with?('.cfg'); o.call(name, *rest, **more, &block) }",
                             "export", "tla", "Passes::Pass")

    assert_equal 2, code
    assert_match(/Permission denied/, err)
    assert_match(/still there: it has changed since, or couldn't be removed/, err)
    assert_equal ["spec/Passes.tla"], files
  ensure
    File.chmod(0o755, path("spec")) if File.directory?(path("spec"))
  end

  # As pnk check does, whatever the app does with the current folder.
  def test_the_folder_is_the_one_that_pnk_started_in
    FileUtils.mkdir_p(path("elsewhere"))
    File.write(path("app.rb"), "#{File.read(path("app.rb"))}\nDir.chdir(\"\#{__dir__}/elsewhere\")\n")
    pass = path("app/passes/aggregates/pass.rb")
    File.write(pass, File.read(pass).sub("{ |pass| pass.rides_left >= 0 }", "{ |pass| pass.rides_left.digits.any? }"))
    out, err, code = pnk("export", "tla", "Passes::Pass")

    assert_equal [0, ""], [code, err]
    assert_equal %w[spec/Passes.cfg spec/Passes.tla], files
    assert_match(%r{ at app/passes/aggregates/pass\.rb:\d+: }, out)
    assert_no_answer(%r{\Aspec/Passes\.tla exists already}, "export", "tla", "Passes::Pass")
    assert_checked
  end

  # A run that was killed between the two files.
  def test_a_spec_without_its_values_says_so
    FileUtils.mkdir_p(path("spec"))
    File.write(path("spec/Passes.tla"), "mine")

    assert_no_answer(%r{\Aspec/Passes\.tla exists already, without spec/Passes\.cfg}, "export", "tla", "Passes::Pass")
    assert_equal "mine", File.read(path("spec/Passes.tla"))
  end

  def test_to_names_another_folder_before_or_after_the_aggregate
    assert_equal 0, pnk("export", "tla", "--to", "a/b", "Crossings::Sailing").last
    assert_equal 0, pnk("export", "tla", "Passes::Pass", "--to", "c").last
    assert_equal %w[a/b/Crossings.cfg a/b/Crossings.tla c/Passes.cfg c/Passes.tla], files
    assert_checked
  end

  def test_what_was_not_followed_is_listed_with_its_line
    pass = path("app/passes/aggregates/pass.rb")
    File.write(pass, File.read(pass).sub("{ |pass| pass.rides_left >= 0 }", "{ |pass| pass.rides_left.digits.any? }"))
    line = File.readlines(pass).index { |text| text.include?("digits") } + 1
    out, _, code = pnk("export", "tla", "Passes::Pass")

    assert_equal 0, code
    assert_match(%r{^  a rule of Passes::Pass: "a pass never has fewer than zero rides left", at app/passes/aggregates/pass\.rb:#{line}: Integer#digits}, out)
    assert_match(/^Next: write each of these by hand/, out)
    assert_checked
  end

  # The prover stops it there, as it does any code that fails, so it decides neither the exit code nor what is written.
  def test_code_that_ends_the_program_is_not_followed
    issue = path("app/passes/operations/issue.rb")
    good = File.read(issue)
    ["exit", "exit 1", "exit!", "abort", "raise 'no'"].each_with_index do |ending, at|
      File.write(issue, good.sub("def decide(input) = ", "def decide(input)\n      #{ending}\n      ").sub(/^(\s+\[PassIssued.*)$/, "\\1\n    end"))
      line = File.readlines(issue).index { |text| text.strip == ending } + 1
      out, err, code = pnk("export", "tla", "Passes::Pass", "--to", "of/#{at}")

      assert_equal [0, ""], [code, err], ending
      assert_match(%r{^  what Passes::Issue does to rides_left, at app/passes/operations/issue\.rb:#{line}: it (?:fails there|ends the program)}, out, ending)
      assert_match(/^Next: write each of these by hand/, out)
    end
    assert_checked
  end

  # `pinky.yml` says how far the module is searched, and the spec is tried as far.
  def test_the_bounds_are_those_of_the_module
    File.write(path("pinky.yml"), "search:\n  modules:\n    Passes:\n      steps: 3\n      per_kind: 1\n")

    pnk("export", "tla", "Passes::Pass")
    assert_match(/TLCGet\("level"\) <= 3$/, File.read(path("spec/Passes.tla")))
    assert_match(/^  PassIds = \{pass_id_1\}$/, File.read(path("spec/Passes.cfg")))
    File.write(path("pinky.yml"), "search:\n  step: 3\n")
    assert_no_answer(/Pinky knows no key step/, "export", "tla", "Crossings::Sailing")
    assert_checked
  end

  def test_what_it_does_not_take
    [[], %w[tla], %w[dot Crossings::Sailing], %w[Crossings::Sailing], %w[tla A B], %w[tla A --to], %w[tla --to a], %w[tla A --to --to], %w[tla A --depth 1], %w[tla -x]].each do |rest|
      assert_no_answer(/pnk export takes tla and the name of one aggregate/, "export", *rest)
    end
  end

  def test_an_aggregate_that_does_not_exist
    assert_no_answer(/no aggregate Sailing\. Did you mean Crossings::Sailing\?\nNext: write the full name of one: Crossings::Sailing, Passes::Pass\./, "export", "tla", "Sailing")
    assert_no_answer(/Did you mean Passes::Pass\?/, "export", "tla", "Passes::Pas")
    # An operation isn't one.
    assert_no_answer(/no aggregate Crossings::Board\./, "export", "tla", "Crossings::Board")
  end

  # Without Bundler, whose bundle has it here.
  def test_an_app_without_pinky_tla_is_told_to_add_it
    assert_no_answer(/needs the gem pinky-tla.*\nNext: add gem "pinky-tla", group: :development, require: false .*in the git block that has pinky-cli/, "export", "tla", "Passes::Pass",
                     libraries: LIBRARIES.first(2), env: { "RUBYOPT" => nil, "RUBYLIB" => nil, "BUNDLER_SETUP" => nil })
  end

  def test_an_app_that_does_not_load_or_a_folder_that_can_not_be_made
    File.write(path("notes"), "")
    assert_no_answer(/The spec can't be written: /, "export", "tla", "Passes::Pass", "--to", "notes/spec")
    File.write(path("app.rb"), "raise 'no database'")
    assert_no_answer(/doesn't load: no database/, "export", "tla", "Passes::Pass")
  end
end
