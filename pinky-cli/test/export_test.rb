# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../pinky-core/test/support/plain_ruby"
require_relative "../../pinky-tla/test/support/recorded_java"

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

  # `java` says that pnk asks a Java to connect specs: it then gets the recorded answers (RecordedJava).
  def pnk(*arguments, libraries: LIBRARIES, env: {}, java: false)
    return RecordedJava.across { |option, more| pnk(*arguments, libraries: [*libraries, option], env: { **env, **more }) } if java

    out, err, status = Open3.capture3({ **PlainRuby::ENVIRONMENT, **env }, RbConfig.ruby, *libraries, PNK, *arguments, chdir: @folder)
    [out, err, status.exitstatus]
  end

  # Pinky reads every spec in the folder back, and TLC finds no broken rule in it. The same text, beside the
  # same specs, is checked once.
  def assert_checked
    tla = Pinky::Internal::TLA
    java = RecordedJava.java
    tools = tla::Tools.new(java, library: "#{ROOT}/pinky-tla/test/support/specs/pinky")
    specs = files.grep(/\.tla\z/).map { |file| path(file) }
    refute_empty specs
    specs.each do |spec|
      values = spec.sub(/tla\z/, "cfg")
      beside = Dir.glob("*.tla", base: File.dirname(spec)).sort.map { |file| [file, File.read(File.join(File.dirname(spec), file))] }
      CHECKED[[File.basename(spec), beside, File.read(values)]] ||= begin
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

  # Through Bundler: the gemspecs have to give pnk and pinky-tla.
  def test_it_writes_the_spec_and_its_values
    out, err, status = PlainRuby.through_bundler("pnk", "export", "tla", "Crossings::Sailing", chdir: @folder)

    assert_equal [0, ""], [status.exitstatus, err]
    assert_match(%r{\ACreated spec/Crossings\.tla and spec/Crossings\.cfg\..*\nNext: read spec/Crossings\.tla}, out)
    assert_equal %w[spec/Crossings.cfg spec/Crossings.tla], files
    assert_match(/\A---- MODULE Crossings ----$/, File.read(path("spec/Crossings.tla")))
    assert_match(/^INIT Init\nNEXT Next$/, File.read(path("spec/Crossings.cfg")))
    # Nothing of this machine is in it.
    refute_includes File.read(path("spec/Crossings.tla")), @folder
    assert_checked
  end

  # A spec is in UTF-8, whatever the encoding of what pnk prints (#321).
  def test_a_spec_is_written_in_utf_8
    file = path("app/passes/aggregates/pass.rb")
    File.write(file, File.read(file).sub(/invariant\("/) { "#{$&}\u65e5 " })
    out, err, code = pnk("export", "tla", "Passes::Pass", libraries: [*LIBRARIES, "-E", "ISO-8859-1:UTF-8"])

    assert_equal 0, code, out + err
    assert_includes File.read(path("spec/Passes.tla"), encoding: "UTF-8"), "\u65e5 "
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

  # No Java that works, whatever this machine has.
  def no_java
    z3 = ENV.fetch("PATH").split(File::PATH_SEPARATOR).map { |folder| File.join(folder, "z3") }.find { |file| File.executable?(file) } or skip "it needs Z3"
    FileUtils.mkdir_p(path("only_z3"))
    FileUtils.ln_sf(z3, path("only_z3/z3"))
    { "JAVA_HOME" => nil, "PATH" => path("only_z3"), "HOME" => @folder, "XDG_CACHE_HOME" => @folder }
  end

  # Crossings has a flow that uses a pass, so its spec uses the one of Passes when that is there.
  def test_it_connects_to_the_spec_that_is_there
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    out, err, code = pnk("export", "tla", "Crossings::Sailing", java: true)

    assert_equal [0, ""], [code, err]
    assert_match(%r{^It uses what spec/Passes\.tla says now\.$}, out)
    assert_match(/^Passes == INSTANCE Passes WITH pass <- passes_pass,$/, File.read(path("spec/Crossings.tla")))
    assert_checked
  end

  # The next step of a spec that exists is to write one elsewhere, where no other spec is.
  def test_it_connects_to_the_specs_of_the_app_from_another_folder
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    out, err, code = pnk("export", "tla", "Crossings::Sailing", "--to", "tmp/spec", java: true)

    assert_equal [0, ""], [code, err]
    assert_match(%r{^It uses what spec/Passes\.tla}, out)
    assert_match(%r{^tmp/spec/Crossings\.tla can only be read beside spec/Passes\.tla: put them in one folder\.$}, out)
    FileUtils.mv(Dir.glob(path("tmp/spec/*")), path("spec"))
    assert_checked
  end

  def test_java_is_asked_for_only_to_connect
    _, err, code = pnk("export", "tla", "Crossings::Sailing", "--to", "alone", env: no_java)
    assert_equal [0, ""], [code, err]
    assert_equal 0, pnk("export", "tla", "Passes::Pass", env: no_java).last
    assert_no_answer(/needs Java/, "export", "tla", "Crossings::Sailing", env: no_java)
  end

  # A person changed the other spec: nothing is written, and the message names that file.
  def test_a_mistake_in_the_other_spec_is_named_there
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    spec = path("spec/Passes.tla")
    text = File.read(spec)
    { ["UseRides_after(before", "TakeRides_after(before"] => %r{spec/Passes\.tla},
      ["Next == Operations \\/ Environment", "Next == Operations"] => %r{in the specs that it uses.*\n  spec/Passes\.tla:\d+: Next has to be} }.each do |(right, wrong), words|
      changed = text.sub(right) { wrong }
      refute_equal text, changed
      File.write(spec, changed)
      assert_no_answer(words, "export", "tla", "Crossings::Sailing", java: true)
    end
  end

  # Passes also boards a sailing now, so Crossings and Passes use each other. The app doesn't load, and nothing is written (RFC 0036). Its
  # twin is test_it_connects_to_the_spec_that_is_there: with the flow in Crossings, as BoardWithPass is, the spec uses Passes.tla.
  def test_two_modules_that_use_each_other
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    FileUtils.mkdir_p(path("app/passes/flows"))
    File.write(path("app/passes/flows/use_and_board.rb"), "module Passes\n  class UseAndBoard < Pinky::Flow\n    part UseRides, rides: :passengers\n    part Crossings::Board\n  end\nend\n")
    File.write(path("app/passes.rb"), File.read(path("app/passes.rb")).sub("exposes :issue", "exposes :use_and_board, :issue"))
    File.write(path("app/crossings.rb"), File.read(path("app/crossings.rb")).sub("extend Pinky::BoundedContext\n", "\\0  exposes :board, to: :flows\n"))
    said = "The app doesn't load: Crossings and Passes use each other: a flow of each one has a part of another one. Pinky refuses that. (ArgumentError, at app.rb:7)\n" \
           "  Crossings::BoardWithPass (app/crossings/flows/board_with_pass.rb:5) has a part of Passes: Passes::UseRides.\n" \
           "  Crossings::OpenWithPass (app/crossings/flows/open_with_pass.rb:7) has a part of Passes: Passes::UseRides.\n" \
           "  Passes::UseAndBoard (app/passes/flows/use_and_board.rb:4) has a part of Crossings: Crossings::Board.\n" \
           "Next: move Passes::UseAndBoard into Crossings, so that Crossings uses the others and none of them uses Crossings. Then run this again.\n"

    # Every command that loads the app stops there.
    [%w[export tla Crossings::Sailing], %w[check], %w[explain], %w[console], %w[spec spec/Passes.tla]].each do |command|
      assert_equal said, assert_no_answer(/\AThe app doesn't load: /, *command), command.join(" ")
    end
  end

  # A module Berths, whose one flow has these parts.
  def add_berths(flow, parts)
    FileUtils.mkdir_p(path("app/berths/aggregates"))
    FileUtils.mkdir_p(path("app/berths/operations"))
    FileUtils.mkdir_p(path("app/berths/flows"))
    File.write(path("app/berths.rb"), "module Berths\n  extend Pinky::BoundedContext\n  exposes :open_berth, :#{flow}\nend\n")
    File.write(path("app/berths/events.rb"), "module Berths\n  class BerthOpened < Pinky::Event\n    field :length, Integer\n  end\nend\n")
    File.write(path("app/berths/aggregates/berth.rb"), <<~RUBY)
      module Berths
        class Berth < Pinky::Aggregate
          field :length, Integer

          evolve { creates(BerthOpened) { |event| new(length: event.length) } }
        end
      end
    RUBY
    File.write(path("app/berths/operations/open_berth.rb"), <<~RUBY)
      module Berths
        class OpenBerth < Pinky::Operation
          creates Berth
          emits BerthOpened
          input { field :length, Integer, min: 1 }

          def decide(input) = [BerthOpened.new(length: input.length)]
        end
      end
    RUBY
    File.write(path("app/berths/flows/#{flow}.rb"), "module Berths\n  class #{flow.split("_").map(&:capitalize).join} < Pinky::Flow\n#{parts}  end\nend\n")
  end

  # Berths also has a flow that uses rides, so the export of Crossings reads spec/Berths.tla to compare it. What can't be read there is
  # named there, and not in the spec that Crossings uses (#518).
  def test_a_spec_that_is_read_to_compare_is_named_there
    add_berths("open_with_pass", "    part Passes::UseRides, rides: :length\n    part OpenBerth\n")
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    assert_equal 0, pnk("export", "tla", "Berths::Berth", java: true).last
    berths = File.read(path("spec/Berths.tla"))
    File.write(path("spec/Berths.tla"), berths.sub("EXTENDS Integers, TLC\n", "EXTENDS Integers, Sequences, TLC\nSome == SubSeq(<<1, 2>>, 1, 1)\n"))

    err = assert_no_answer(%r{\ACrossings can't be connected, since spec/Berths\.tla can't be read\. .*\n  Pinky doesn't read this part of TLA\+:\n    spec/Berths\.tla:\d+: SubSeq\n},
                           "export", "tla", "Crossings::Sailing", java: true)
    assert_match(%r{^Next: correct that in spec/Berths\.tla, then run this again\.$}, err)
    refute_includes err, "spec/Passes.tla"
    # Its twin: as it was exported, it is read.
    File.write(path("spec/Berths.tla"), berths)
    assert_equal 0, pnk("export", "tla", "Crossings::Sailing", java: true).last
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

  # Every file in spec/, also one that is neither a .tla nor a .cfg.
  def left = Dir.glob("spec/*", File::FNM_DOTMATCH, base: @folder).select { |file| File.file?(path(file)) }.sort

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
      # The .tla that this run had made by then stays, and is named.
      assert_equal type == "cfg", err.lines.first.end_with?(" This run made spec/Passes.tla, and left it there.\n")
      assert_equal ["spec/Passes.tla", theirs].uniq.sort, left
      FileUtils.rm_r(path("spec"))
    end
  end

  SAVES = { "in place" => "File.write('spec/Passes.tla', 'mine')",
            "by a rename" => "(File.write('spec/theirs~', 'mine'); File.rename('spec/theirs~', 'spec/Passes.tla'))" }.freeze

  # A person saves at the moment that `hook` names, in Ruby's own File. No path of the command deletes or writes over a file
  # under the spec's name (found by chirp and printfarm on #247).
  def saved(save, hook, taken: false)
    cfg = "Dir.mkdir('spec'); File.write('spec/Passes.cfg', 'theirs'); " if taken
    out, err, code = meanwhile("#{cfg}#{format(hook, save)}", "export", "tla", "Passes::Pass")
    assert_equal [2, ""], [code, out]
    assert_equal "mine", File.read(path("spec/Passes.tla"))
    assert_equal ["spec/Passes.cfg", "spec/Passes.tla"].last(taken ? 2 : 1), left
    err
  ensure
    FileUtils.rm_rf(path("spec"))
  end

  def test_a_spec_that_is_saved_just_before_this_run_makes_it_is_kept
    writing = "File.prepend(Module.new { def write(...) = (%s; super) })"
    naming = "File.singleton_class.prepend(Module.new { def link(...) = (%s; super) })"
    SAVES.each_value do |save|
      [writing, naming].each { |hook| assert_match(%r{\Aspec/Passes\.tla exists already}, saved(save, hook)) }
    end
  end

  # A name that appeared before its text would be a file that someone could read, or save, half written.
  def test_a_name_appears_with_its_whole_text
    sizes = path("sizes")
    naming = "File.singleton_class.prepend(Module.new { def link(from, to) = (File.write('#{sizes}', \"\#{File.size(from)}\\n\", mode: 'a'); super) })"
    _, err, code = meanwhile(naming, "export", "tla", "Passes::Pass")

    assert_equal [0, ""], [code, err]
    assert_equal %w[tla cfg].map { |type| File.size(path("spec/Passes.#{type}")) }, File.readlines(sizes).map(&:to_i)
  end

  # The .cfg is someone's, so the run ends once the .tla is there.
  def test_a_spec_that_is_saved_after_this_run_made_it_is_kept
    deleting = "File.singleton_class.prepend(Module.new { def delete(...) = (%s; super) })"
    naming = "File.singleton_class.prepend(Module.new { def link(from, to) = (to.end_with?('.cfg') && %s; super) })"
    SAVES.each_value do |save|
      [deleting, naming].each { |hook| assert_match(/This run made spec\/Passes\.tla, and left it there\./, saved(save, hook, taken: true)) }
    end
  end

  # Emptied, as an editor does before it writes, or with its end taken out by a person.
  def test_a_spec_that_was_cut_short_since_is_kept
    [0, 20].each do |size|
      naming = "File.singleton_class.prepend(Module.new { def link(from, to) = (to.end_with?('.cfg') && File.truncate('spec/Passes.tla', #{size}); super) })"
      _, err, code = meanwhile("Dir.mkdir('spec'); File.write('spec/Passes.cfg', 'theirs'); #{naming}", "export", "tla", "Passes::Pass")

      assert_equal 2, code
      assert_equal size, File.size(path("spec/Passes.tla"))
      assert_match(/This run made/, err)
      FileUtils.rm_r(path("spec"))
    end
  end

  def test_a_disk_that_is_full
    full = "File.prepend(Module.new { def write(text) = path.include?('Passes.%s') ? (super(text[0, 20]); flush; raise Errno::ENOSPC) : super })"
    _, err, code = meanwhile(format(full, "tla"), "export", "tla", "Passes::Pass")
    assert_equal [2, []], [code, left]
    assert_equal "The spec can't be written: No space left on device.\nNext: correct that, and try again.\n", err

    _, err, code = meanwhile(format(full, "cfg"), "export", "tla", "Passes::Pass")
    assert_equal [2, ["spec/Passes.tla"]], [code, left]
    assert_match(/No space left on device\. This run made spec\/Passes\.tla, and left it there\.$/, err)
    # Trying the same again would be refused, so the next step is one that works.
    assert_equal 0, pnk(*err[/^Next: correct that, .*pnk (export .*)\.$/, 1].split).last
  end

  def test_a_folder_that_turns_read_only
    skip "root can write anywhere" if Process.uid.zero?
    _, err, code = meanwhile("File.singleton_class.prepend(Module.new { def open(name, ...) = (name.to_s.include?('Passes.cfg') && File.chmod(0o555, 'spec'); super) })", "export", "tla", "Passes::Pass")

    assert_equal [2, ["spec/Passes.tla"]], [code, left]
    assert_match(/Permission denied.* This run made spec\/Passes\.tla, and left it there\.$/, err)
  ensure
    File.chmod(0o755, path("spec")) if File.directory?(path("spec"))
  end

  # The folder turns read-only once the text is there, so its file can't be removed either (#273). The first error stays the main one.
  def test_a_text_that_stays_beside_the_spec_is_named
    skip "root can write anywhere" if Process.uid.zero?
    %w[tla cfg].each do |type|
      naming = "File.singleton_class.prepend(Module.new { def link(from, to) = (to.end_with?('.#{type}') && File.chmod(0o555, 'spec'); super) })"
      _, err, code = meanwhile(naming, "export", "tla", "Passes::Pass")
      stayed = left.grep(/\.new\z/)

      assert_equal [2, 1], [code, stayed.size]
      assert_match(%r{\Aspec/Passes\.#{type}\.\h{16}\.new\z}, stayed.first)
      assert_match(/\AThe spec can't be written: Permission denied @ rb_file_s_link /, err)
      assert_includes err.lines.first, " This run couldn't remove #{stayed.first}: remove it by hand."
      assert_equal type == "cfg", err.include?("This run made spec/Passes.tla, and left it there.")
      assert_equal 1, err.scan("Next: ").size
    ensure
      File.chmod(0o755, path("spec"))
      FileUtils.rm_r(path("spec"))
    end
  end

  # What someone saved meanwhile is still what stops the run, and a spec that is whole is still written.
  def test_a_text_that_stays_hides_nothing_else
    stays = "File.singleton_class.prepend(Module.new { def delete(file) = file.end_with?('.new') ? raise(Errno::EACCES) : super })"
    out, err, code = meanwhile("#{stays}; Dir.mkdir('spec'); File.write('spec/Passes.tla', 'mine')", "export", "tla", "Passes::Pass")
    assert_equal ["", 2, "mine"], [out, code, File.read(path("spec/Passes.tla"))]
    assert_match(%r{\Aspec/Passes\.tla exists already, .* This run couldn't remove spec/Passes\.tla\.\h+\.new: remove it by hand\.$}, err)
    FileUtils.rm_r(path("spec"))

    out, err, code = meanwhile(stays, "export", "tla", "Passes::Pass")
    assert_equal ["", 0], [err, code]
    assert_match(%r{\ACreated .*\nThis run couldn't remove spec/Passes\.tla\.\h+\.new and spec/Passes\.cfg\.\h+\.new: remove them by hand\.\nNext: }, out)
    assert_checked
  end

  # A text that is gone by then didn't stay.
  def test_a_text_that_someone_else_removed_is_not_named
    gone = "File.singleton_class.prepend(Module.new { def delete(file) = (File.unlink(file); super) })"
    out, err, code = meanwhile(gone, "export", "tla", "Passes::Pass")

    assert_equal ["", 0], [err, code]
    assert_match(/\ACreated /, out)
    refute_includes out, "couldn't remove"
  end

  # Runs an export in which `code` runs right after the file of this type got its name.
  def once_made(type, code)
    meanwhile("File.singleton_class.prepend(Module.new { def link(from, to) = super.tap { (#{code}) if to.end_with?('.#{type}') } })", "export", "tla", "Passes::Pass")
  end

  # "Created" is only said of files that are there (found by chirp on #339).
  def test_a_spec_that_is_removed_while_the_export_runs_is_not_called_created
    both = "spec/Passes.tla and spec/Passes.cfg"
    { ["cfg", "FileUtils.rm_rf('spec')"] => both, ["cfg", "File.rename('spec', 'moved')"] => both, ["cfg", "File.unlink(to)"] => "spec/Passes.cfg",
      ["tla", "FileUtils.rm_rf('spec')"] => "", ["cfg", "FileUtils.rm_rf('spec'); File.write('spec', 'mine')"] => both }.each do |(type, code), gone|
      out, err, status = once_made(type, code)

      assert_equal ["", 2], [out, status], code
      assert_match(/\AThe spec can't be written: No such file or directory.*#{Regexp.escape(gone)}\./, err)
      refute_includes err, "couldn't remove"
      # What this run left there is named, and only that.
      assert_equal files.include?("spec/Passes.tla"), err.include?("This run made spec/Passes.tla, and left it there.")
      assert_equal files.include?("spec/Passes.tla"), err.include?("write both files in a folder")
      assert_equal 1, err.scan("Next: ").size
    ensure
      %w[spec moved].each { |one| FileUtils.rm_rf(path(one)) }
    end
  end

  # Files in a folder that turned unreadable are still there (found by tickoff on #364).
  def test_a_spec_in_a_folder_that_is_locked_while_the_export_runs_is_not_called_gone
    skip "root can look in every folder" if Process.uid.zero?
    out, err, code = once_made("cfg", "File.chmod(0o600, 'spec')")
    File.chmod(0o755, path("spec"))

    assert_equal ["", 0], [err, code]
    assert_match(/\ACreated spec\/Passes\.tla and spec\/Passes\.cfg\./, out)
    assert_equal ["spec/Passes.cfg", "spec/Passes.tla"], files

    # What this run left there is named, also when nobody can look at it.
    FileUtils.rm_r(path("spec"))
    _, err, code = once_made("tla", "File.chmod(0o600, 'spec')")
    File.chmod(0o755, path("spec"))
    assert_equal [2, ["spec/Passes.tla"]], [code, files]
    assert_match(/\AThe spec can't be written: Permission denied .*This run made spec\/Passes\.tla, and left it there\./, err)
  end

  # Whether a spec is there isn't known then, so it isn't said.
  def test_a_folder_that_was_locked_before_the_export_says_so
    skip "root can look in every folder" if Process.uid.zero?
    Dir.mkdir(path("spec"))
    [false, true].each do |there|
      File.write(path("spec/Passes.tla"), "mine") if there
      File.chmod(0o600, path("spec"))
      out, err, code = pnk("export", "tla", "Passes::Pass")

      assert_equal ["", 2], [out, code]
      assert_match(/\AThe spec can't be written: Permission denied .*\nNext: correct that, and try again\.\n\z/, err)
    ensure
      File.chmod(0o755, path("spec"))
    end
    assert_equal [["spec/Passes.tla"], "mine"], [files, File.read(path("spec/Passes.tla"))]
  end

  # A run that was killed leaves its text, and no later run may be refused for it: each has a name of its own (#273).
  def test_what_a_killed_run_left_stops_no_other
    killed = "File.singleton_class.prepend(Module.new { def link(...) = Process.kill(:KILL, Process.pid) })"
    meanwhile(killed, "export", "tla", "Passes::Pass")
    stayed = left
    assert_equal 1, stayed.size
    assert_match(/\.new\z/, stayed.first)

    _, err, code = pnk("export", "tla", "Passes::Pass")
    assert_equal [0, ""], [code, err]
    assert_equal [*stayed, "spec/Passes.cfg", "spec/Passes.tla"].sort, left
  end

  # It never writes in place instead.
  def test_a_disk_without_hard_links
    %w[ENOTSUP EPERM].each do |error|
      _, err, code = meanwhile("File.define_singleton_method(:link) { |*| raise Errno::#{error} }", "export", "tla", "Passes::Pass")

      assert_equal [2, []], [code, left]
      assert_match(/\AThe spec can't be written: spec is on a disk that can't make hard links/, err)
      assert_match(/^Next: .*--to FOLDER/, err)
    end
  end

  def test_the_next_step_names_a_folder_that_is_free
    assert_equal 0, pnk("export", "tla", "Passes::Pass", "--to", "tmp/spec").last
    ["./tmp/spec", "tmp/spec/", "tmp/../tmp/spec", path("tmp/spec")].each do |same|
      assert_no_answer(/ --to tmp\/spec2\.$/, "export", "tla", "Passes::Pass", "--to", same)
    end
    assert_equal 0, pnk("export", "tla", "Passes::Pass", "--to", "tmp/spec2").last
    # A .cfg alone takes the place too.
    File.delete(path("tmp/spec2/Passes.tla"))
    %w[tmp/spec tmp/spec2].each do |taken|
      err = assert_no_answer(/ --to tmp\/spec3\.$/, "export", "tla", "Passes::Pass", "--to", taken)
      assert_equal 0, pnk(*err[/pnk (export .*)\.$/, 1].split).last
      FileUtils.rm_r(path("tmp/spec3"))
    end
    assert_checked
  end

  # A folder that can't be searched may hold a spec, and one that can't be written takes none: neither is suggested, and the
  # suggestion works as written (#366).
  def test_the_next_step_names_no_folder_that_pnk_cannot_use
    skip "root can look in and write every folder" if Process.uid.zero?
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    FileUtils.mkdir_p(path("tmp/spec"))
    { "tmp/spec" => [0o600, 0o500], "tmp" => [0o600, 0o500] }.each do |locked, modes|
      modes.each do |mode|
        File.chmod(mode, path(locked))
        err = assert_no_answer(%r{\Aspec/Passes\.tla exists already}, "export", "tla", "Passes::Pass")
        File.chmod(0o755, path(locked))
        suggested = err[/ --to (\S+)\.$/, 1]
        assert_equal locked == "tmp" ? "new_spec" : "tmp/spec2", suggested, "#{locked} #{mode.to_s(8)}"
        assert_match(/write one in a folder that has no spec of Passes and that pnk can write: /, err)
        File.chmod(mode, path(locked))
        assert_equal 0, pnk(*err[/pnk (export .*)\.$/, 1].split).last, "#{locked} #{mode.to_s(8)}"
        File.chmod(0o755, path(locked))
        FileUtils.rm_r(path(suggested))
      ensure
        File.chmod(0o755, path(locked))
      end
    end
    # The twin: a folder that pnk can search and write, without a spec of Passes, is suggested.
    err = assert_no_answer(/ --to tmp\/spec\.$/, "export", "tla", "Passes::Pass")
    assert_equal 0, pnk(*err[/pnk (export .*)\.$/, 1].split).last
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
    # A module whose folder is a link: Pinky loads what is there too.
    FileUtils.mkdir_p(path("outside"))
    File.symlink(path("outside"), path("app/linked"))
    %w[app/linked outside outside/new].each { |inside| assert_no_answer(%r{is inside app/}, "export", "tla", "Passes::Pass", "--to", inside) }
    File.delete(path("app/linked"))
    # The folder that is suggested isn't in app/ either.
    FileUtils.rm_r(path("tmp"))
    File.symlink(path("app"), path("tmp"))
    err = assert_no_answer(%r{is inside app/}, "export", "tla", "Passes::Pass", "--to", "tmp/spec")
    assert_equal 0, pnk(*err[/pnk (export .*)\.$/, 1].split).last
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

  FAILS = { "a guard" => ["operations/use_rides", "input.rides <= pass.rides_left"], "a rule" => ["aggregates/pass", "pass.rides_left >= 0"],
            "decide" => ["operations/use_rides", "[RidesUsed.new(rides: input.rides)]"], "evolve" => ["aggregates/pass", "pass.with(rides_left: pass.rides_left - event.rides)"] }.freeze

  # The app's code, with `failure` just before what it does in one place.
  def failing(file, code, failure)
    file = path("app/passes/#{file}.rb")
    good = File.read(file)
    assert_equal 1, good.scan(code).size
    File.write(file, good.sub(code) { "(#{failure}; #{code})" })
    yield
  ensure
    File.write(file, good) if good
  end

  # As pnk check does: no answer, with words (found by chirp on #247, #259). The twin is an error of the code itself.
  def test_code_that_runs_out_of_memory_is_no_answer
    FAILS.each do |where, (file, code)|
      ["raise NoMemoryError, 'no memory'", "'a' * (2**62)"].each do |failure|
        failing(file, code, failure) do
          line = File.readlines(path("app/passes/#{file}.rb")).index { |text| text.include?(failure) } + 1
          # Ruby doesn't say where one of its own comes from, so the code that was followed is named: for evolve, the operation's.
          at = failure.start_with?("raise") ? "at app/passes/#{file}\\.rb:#{line}" : "in what app/passes/\\S+\\.rb:\\d+ runs"
          err = assert_no_answer(/\AThe app can't be exported: .* \(NoMemoryError\), #{at}\.\nNext: if the app's own code doesn't explain it, report this to Pinky\.\n\z/, "export", "tla", "Passes::Pass")
          refute_includes err, @folder, where
          assert_empty left, where
        end
      end
      failing(file, code, "raise 'no'") { assert_equal 0, pnk("export", "tla", "Passes::Pass", "--to", "twin/#{where[-4..]}").last, where }
    end
  end

  # Nobody could correct a bug of Pinky without its backtrace. One is after the app's code ran, and one inside the export.
  def test_an_error_of_pinky_itself_keeps_its_backtrace
    %w[NoMemoryError SystemStackError NoMethodError].product(["TLA::Export::Following", "TLA::Export::Writer"]) do |error, place|
      method = place.end_with?("Writer") ? "export" : "explore"
      probe = path("ours.rb")
      File.write(probe, "require 'pinky-tla'\nPinky::Internal::#{place}.prepend(Module.new { def #{method}(...) = (super; raise #{error}, 'ours') })\n")
      out, err, code = pnk("export", "tla", "Passes::Pass", libraries: [*LIBRARIES, "-r#{probe}"])

      assert_equal ["", 2], [out, code], probe
      assert_match(/ours \(#{error}\)$/, err)
      assert_match(/^\s+from /, err)
      refute_match(/^Next:/, err)
      assert_empty files
    end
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

  # The same app with all its modules in app.rb, without load_app, as pnk check takes it (#360). Its spec is the one of the
  # app laid out under app/.
  def test_an_app_in_one_app_rb_exports_as_one_under_app
    aggregates = { "Passes" => "Passes::Pass", "Crossings" => "Crossings::Sailing" }
    # Crossings uses the spec of Passes, which a Java connects.
    aggregates.each_value { |name| assert_equal 0, pnk("export", "tla", name, java: name.start_with?("Crossings")).last }
    File.rename(path("spec"), path("under_app"))
    order = %w[passes passes/events passes/aggregates/pass passes/operations/issue passes/operations/show_pass passes/operations/use_rides
               crossings crossings/events crossings/aggregates/sailing crossings/operations/board crossings/operations/depart
               crossings/operations/schedule crossings/operations/show_sailing crossings/listings/sailings
               crossings/listings/sailings_with_room crossings/flows/board_with_pass crossings/flows/open_with_pass]
    one = order.map { |file| File.read(path("app/#{file}.rb")).sub("# frozen_string_literal: true\n", "") }
    FileUtils.rm_r(path("app"))
    File.write(path("app.rb"), "require \"pinky\"\n#{one.join}")
    aggregates.each do |home, name|
      out, err, code = pnk("export", "tla", name, java: home == "Crossings")

      assert_equal [0, ""], [code, err], name
      assert_match(%r{\ACreated spec/#{home}\.tla and spec/#{home}\.cfg\.}, out)
      %w[tla cfg].each { |type| assert_equal File.read(path("under_app/#{home}.#{type}")), File.read(path("spec/#{home}.#{type}")) }
    end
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
    [[], %w[dot Crossings::Sailing], %w[Crossings::Sailing], %w[tla A B], %w[tla A --to], %w[tla --to], %w[tla A --to --to], %w[tla A --depth 1], %w[tla -x]].each do |rest|
      assert_no_answer(/pnk export takes tla, and the name of one aggregate or none\.\nNext: write pnk export tla to export every module, or pnk export tla AGGREGATE/, "export", *rest)
    end
  end

  # Without a name, every module (RFC 0035). Crossings has a flow that uses a pass, so Passes comes first, and Crossings uses its spec.
  def test_every_module_the_one_that_is_used_first
    out, err, code = pnk("export", "tla", java: true)

    assert_equal [0, ""], [code, err]
    assert_equal <<~TEXT, out
      Passes: created spec/Passes.tla and spec/Passes.cfg.
      Crossings: created spec/Crossings.tla and spec/Crossings.cfg.
        It uses what spec/Passes.tla says now.
        What other modules do is here from the code, or from their own specs. What these lines say of it isn't used or checked here:
          spec/Passes.tla:40: Crossings_BoardWithPass
          spec/Passes.tla:47: Crossings_OpenWithPass
      Created 2 specs. An export never writes over them, so from here they are yours.
      Next: read spec/Passes.tla, and correct what isn't what you meant. Then read the others in the order above.
    TEXT
    assert_match(/^Passes == INSTANCE Passes WITH pass <- passes_pass,$/, File.read(path("spec/Crossings.tla")))

    # Run again, it writes nothing, and all is done.
    written = files.to_h { |file| [file, File.read(path(file))] }
    out, err, code = pnk("export", "tla")
    assert_equal [0, ""], [code, err]
    assert_equal <<~TEXT, out
      Passes: left alone, since spec/Passes.tla is there already.
      Crossings: left alone, since spec/Crossings.tla is there already.
      Every aggregate is in a spec. An export never writes over one.
      Next: change a spec by hand. To export one again, write it elsewhere, such as pnk export tla Passes::Pass --to tmp/spec.
    TEXT
    assert_equal written, files.to_h { |file| [file, File.read(path(file))] }
    # Its next step works.
    assert_equal 0, pnk(*out[/pnk (export .*)\.$/, 1].split, java: true).last
    assert_includes files, "tmp/spec/Passes.tla"
  end

  # The order doesn't depend on the order of the names: a module that is used comes first, also when its name comes first.
  def test_the_order_is_that_of_what_is_used
    FileUtils.mv(path("app/passes"), path("app/aboard"))
    FileUtils.mv(path("app/passes.rb"), path("app/aboard.rb"))
    Dir.glob(path("app/**/*.rb")).each { |file| File.write(file, File.read(file).gsub("Passes", "Aboard")) }
    out, err, code = pnk("export", "tla", java: true)

    assert_equal [0, ""], [code, err]
    assert_equal ["Aboard", "Crossings"], out.scan(/^(\w+): created/).flatten
    assert_match(/^Aboard == INSTANCE Aboard WITH /, File.read(path("spec/Crossings.tla")))
  end

  # A spec that is there is left alone, and the other one uses it. A .tla without its .cfg is left alone too.
  def test_every_module_leaves_a_spec_alone_and_uses_it
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    mine = "#{File.read(path("spec/Passes.tla"))}\\* mine\n"
    File.write(path("spec/Passes.tla"), mine)
    out, err, code = pnk("export", "tla", java: true)

    assert_equal [0, ""], [code, err]
    assert_match(%r{\APasses: left alone, since spec/Passes\.tla is there already\.\nCrossings: created spec/Crossings\.tla and spec/Crossings\.cfg\.\n  It uses what spec/Passes\.tla says now\.$}, out)
    assert_match(/^Created 1 spec\. An export never writes over it, so from here it is yours\.\nNext: read spec\/Crossings\.tla/, out)
    assert_equal mine, File.read(path("spec/Passes.tla"))

    File.delete(path("spec/Passes.cfg"))
    out, _, code = pnk("export", "tla")
    assert_equal 0, code
    assert_match(%r{\APasses: left alone, since spec/Passes\.tla is there already, without spec/Passes\.cfg\.$}, out)
  end

  # One failure stops none of the others, and the exit code is 2. Berths comes first, by its name.
  def test_one_failure_stops_no_other_export
    FileUtils.mkdir_p(path("app/berths/aggregates"))
    FileUtils.mkdir_p(path("app/berths/operations"))
    File.write(path("app/berths.rb"), "module Berths\n  extend Pinky::BoundedContext\n  exposes :open_berth\nend\n")
    File.write(path("app/berths/events.rb"), "module Berths\n  class BerthOpened < Pinky::Event\n    field :length, Integer\n  end\nend\n")
    File.write(path("app/berths/aggregates/berth.rb"), <<~RUBY)
      module Berths
        class Berth < Pinky::Aggregate
          field :l\u00e4ngd, Integer

          evolve { creates(BerthOpened) { |event| new(l\u00e4ngd: event.length) } }
        end
      end
    RUBY
    File.write(path("app/berths/operations/open_berth.rb"), <<~RUBY)
      module Berths
        class OpenBerth < Pinky::Operation
          creates Berth
          emits BerthOpened
          input { field :length, Integer, min: 1 }

          def decide(input) = [BerthOpened.new(length: input.length)]
        end
      end
    RUBY
    out, err, code = pnk("export", "tla", java: true)

    assert_equal 2, code
    assert_equal "Berths: TLA+ can't write the name \"l\u00e4ngd\".\n  Next: give it a name of ASCII letters, digits and _, with a letter in it.\n", err
    assert_equal ["Passes", "Crossings"], out.scan(/^(\w+): created/).flatten
    assert_match(/^Created 2 specs, and 1 export failed\. .*\n1 aggregate is in no spec: Berths::Berth\.\nNext: do what the Next: line of the failure says, then run pnk export tla again\.\n\z/, out)
    assert_equal %w[spec/Crossings.cfg spec/Crossings.tla spec/Passes.cfg spec/Passes.tla], files
  end

  # Only a missing Z3 stops them all, since each export needs it.
  def test_a_missing_z3_stops_every_export
    out, err, code = pnk("export", "tla", env: { "PATH" => path("nothing") })

    assert_equal [2, ""], [code, out]
    assert_match(/\AZ3 can't be started: .*\nNext: install Z3/, err)
    assert_empty files
  end

  # A module whose aggregates no flow connects: its spec has those of one, and each run names the others, with exit code 1 (RFC 0035).
  def test_an_aggregate_that_no_spec_has_is_named_on_each_run
    add_a_card
    out, err, code = pnk("export", "tla", java: true)

    assert_equal [1, ""], [code, err]
    assert_includes out, <<~TEXT
      Passes: created spec/Passes.tla and spec/Passes.cfg, from Passes::Pass.
        No flow connects Passes::Punchcard with Passes::Pass, so this spec doesn't have it.
        Next: to add it, export it elsewhere, pnk export tla Passes::Punchcard --to tmp/spec, then copy in what is missing.
      Crossings: created spec/Crossings.tla and spec/Crossings.cfg.
    TEXT
    assert_match(/^1 aggregate is in no spec: Passes::Punchcard\.\nNext: read spec\/Passes\.tla/, out)

    out, err, code = pnk("export", "tla")
    assert_equal [1, ""], [code, err]
    assert_equal <<~TEXT, out
      Passes: left alone, since spec/Passes.tla is there already.
        spec/Passes.tla has no variable for Passes::Punchcard, so no spec has that aggregate.
        Next: to add it, export it elsewhere, pnk export tla Passes::Punchcard --to tmp/spec, then copy in what is missing.
      Crossings: left alone, since spec/Crossings.tla is there already.
      1 aggregate is in no spec: Passes::Punchcard.
      Next: export Passes::Punchcard elsewhere, pnk export tla Passes::Punchcard --to tmp/spec, then copy in what is missing.
    TEXT
    # Its next step works.
    assert_equal 0, pnk(*out[/^Next: .*?pnk (export tla \S+ --to \S+),/, 1].split).last
    assert_includes files, "tmp/spec/Passes.tla"

    # Once the spec declares it, in any form that TLA+ allows, all is done.
    spec = File.read(path("spec/Passes.tla"))
    ["VARIABLE pass,\n  punchcard", "VARIABLES pass \\* and\n  , (* one (* more *) *) punchcard"].each do |declared|
      File.write(path("spec/Passes.tla"), spec.sub("VARIABLES pass", declared))
      out, err, code = pnk("export", "tla")
      assert_equal [0, ""], [code, err], declared
      assert_match(/^Every aggregate is in a spec\./, out)
    end
  end

  # A second aggregate of Passes, which no flow connects with a pass. It comes after Pass by name.
  def add_a_card(name = "Punchcard", to_flows: false)
    File.write(path("app/passes/events.rb"), File.read(path("app/passes/events.rb")).sub(/end\n\z/, "\n  class CardGiven < Pinky::Event\n    field :points, Integer\n  end\nend\n"))
    File.write(path("app/passes/aggregates/#{name.downcase}.rb"), <<~RUBY)
      module Passes
        class #{name} < Pinky::Aggregate
          field :points, Integer

          evolve { creates(CardGiven) { |event| new(points: event.points) } }
        end
      end
    RUBY
    File.write(path("app/passes/operations/give_card.rb"), <<~RUBY)
      module Passes
        class GiveCard < Pinky::Operation
          creates #{name}
          emits CardGiven
          input { field :points, Integer, min: 0 }

          def decide(input) = [CardGiven.new(points: input.points)]
        end
      end
    RUBY
    File.write(path("app/passes.rb"), File.read(path("app/passes.rb")).then { |text| to_flows ? text.sub("exposes :use_rides", "exposes :use_rides, :give_card") : text.sub("exposes :issue", "exposes :give_card, :issue") })
  end

  # Passes::Card comes before Passes::Pass by name, and each brings in one aggregate. Crossings needs passes, so the spec of Passes starts
  # from Passes::Pass: one of Card would stop Crossings on every run, and the named export of Crossings too (found in review).
  def test_a_tie_breaks_for_what_another_module_needs
    add_a_card("Card")
    out, err, code = pnk("export", "tla", java: true)

    assert_equal [1, ""], [code, err]
    assert_match(/\APasses: created spec\/Passes\.tla and spec\/Passes\.cfg, from Passes::Pass, which Crossings needs\.\n  No flow connects Passes::Card with Passes::Pass/, out)
    assert_match(/^1 aggregate is in no spec: Passes::Card\.$/, out)
    assert_match(/^VARIABLES pass$/, File.read(path("spec/Passes.tla")))
    assert_match(/^Passes == INSTANCE Passes WITH pass <- passes_pass,$/, File.read(path("spec/Crossings.tla")))
    # The named export still works beside it.
    assert_equal 0, pnk("export", "tla", "Crossings::Sailing", "--to", "tmp/spec", java: true).last
  end

  # A spec that is there lacks what another module needs: that one isn't written, and the next step says how to add it.
  def test_a_spec_there_that_lacks_what_is_needed_is_named
    add_a_card("Card")
    assert_equal 0, pnk("export", "tla", "Passes::Card").last
    out, err, code = pnk("export", "tla")

    assert_equal 2, code
    assert_equal "Crossings: spec/Passes.tla has no variable for Passes::Pass, and the spec of Crossings needs it from there, so it wasn't written.\n" \
                 "  Next: add Passes::Pass to spec/Passes.tla: export it elsewhere, pnk export tla Passes::Pass --to tmp/spec, then copy in what is missing. " \
                 "Then run pnk export tla again.\n", err
    assert_match(/^Next: do what the Next: line of Crossings says, on standard error, then run pnk export tla again\.\n\z/, out)
    assert_equal %w[spec/Passes.cfg spec/Passes.tla], files
  end

  # Crossings needs passes and Berths needs cards, and no spec of Passes can have both: nothing is written, and the next step names them.
  def test_two_aggregates_that_no_spec_can_have_both_write_nothing
    add_a_card("Card", to_flows: true)
    add_berths("open_with_card", "    part Passes::GiveCard\n    part OpenBerth\n")
    err = assert_no_answer(/\ANo spec was written: no spec of Passes can have both Passes::Card, which Berths needs, and Passes::Pass, which Crossings needs, since no flow connects them\.\n/,
                           "export", "tla")
    assert_match(/^Next: choose which of them spec\/Passes\.tla has, and export it by name first, such as pnk export tla Passes::Card\. Then run pnk export tla again\.\n\z/, err)
  end

  # A spec whose variables Pinky can't tell apart is a failure of its module, with the file named, and the others go on. The forms are
  # tested in export_declared_test.rb.
  def test_a_spec_whose_variables_can_not_be_read_is_named
    add_a_card
    assert_equal 1, pnk("export", "tla", java: true).last
    spec = File.read(path("spec/Passes.tla"))
    File.write(path("spec/Passes.tla"), spec.sub("====", "---- MODULE Inner ----\nVARIABLE punchcard\n====\n===="))
    out, err, code = pnk("export", "tla")

    assert_equal 2, code
    assert_equal "Passes: Pinky can't read which variables spec/Passes.tla declares: it has a module inside it.\n  Next: correct that in spec/Passes.tla, then run pnk export tla again.\n", err
    assert_match(/^Crossings: left alone/, out)
  end

  # Every spec goes in that folder, and the specs of spec/ are used from there, as with a name.
  def test_every_module_to_another_folder
    assert_equal 0, pnk("export", "tla", "Passes::Pass").last
    out, err, code = pnk("export", "tla", "--to", "tmp/spec", java: true)

    assert_equal [0, ""], [code, err]
    assert_equal %w[spec/Passes.cfg spec/Passes.tla tmp/spec/Crossings.cfg tmp/spec/Crossings.tla tmp/spec/Passes.cfg tmp/spec/Passes.tla], files
    assert_match(%r{^  It uses what tmp/spec/Passes\.tla says now\.$}, out)
    assert_no_answer(%r{app/spec is inside app/}, "export", "tla", "--to", "app/spec")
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
