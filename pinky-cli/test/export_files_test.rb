# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "tmpdir"
require "pinky-cli"

# How `pnk export tla` writes its two files, in this process (#547). A person may save, remove or lock them while it runs, and
# a disk may fail: no path of the command deletes or writes over a file under the spec's name. Each case calls the part that
# writes (CLI::Export.write), with the moment that it names hooked into Ruby's own File. export_test.rb runs pnk as a program.
class ExportFilesTest < Minitest::Test
  Export = Pinky::Internal::CLI::Export
  TLA = "---- MODULE Passes ----\n====\n"
  CFG = "INIT Init\nNEXT Next\n"
  # What the report needs of an export that uses nothing and left nothing out.
  Written = Data.define(:uses, :notes, :untried, :gaps)

  def setup
    @folder = File.realpath(Dir.mktmpdir("pnk export files"))
    @was = Dir.pwd
    # The app's folder is the one that pnk started in.
    Dir.chdir(@folder)
  end

  def teardown
    Dir.chdir(@was)
    FileUtils.chmod_R(0o755, @folder)
    FileUtils.remove_entry(@folder)
  end

  def path(file) = File.join(@folder, file)
  def files = Dir.glob("**/*.{tla,cfg}", base: @folder).sort
  # Every file in spec/, also one that is neither a .tla nor a .cfg.
  def left = Dir.glob("spec/*", File::FNM_DOTMATCH, base: @folder).select { |file| File.file?(path(file)) }.sort
  # What the next step tells a person to remove.
  def removed(err) = err[/^Next: .*/].to_s[/remove (.*?), and/, 1].to_s

  # Writes the spec of Passes::Pass in `folder`, and gives the texts that stayed beside it.
  def write(folder = "spec") = Export.__send__(:write, folder, { "#{folder}/Passes.tla" => TLA, "#{folder}/Passes.cfg" => CFG }, "Passes::Pass")

  # What pnk prints as an error when the files can't be written. It goes through pnk's own CLI.run, with the export
  # replaced by the write alone: exit code 2, nothing on the output, and the message as the error.
  def refused
    test = self
    code = nil
    out, err = capture_io { code = hooked(Export.singleton_class, :run, ->(*) { test.write }) { Pinky::Internal::CLI.run(%w[export tla Passes::Pass]) } }

    assert_equal [2, ""], [code, out]
    err.delete_suffix("\n")
  end

  # What pnk prints once both files are there.
  def reported(left) = capture_io { Export.__send__(:report, %w[spec/Passes.tla spec/Passes.cfg], Written.new([], [], [], []), "spec", left) }.first

  # Runs the block with `name` of `owner` replaced by `hook`, which runs in the object's place and calls the real method with
  # `original`. It is off again after the block, and inside the hook. Ruby can't take a prepended module out again, so each
  # call leaves one on `owner` for the rest of the file, off: it only calls the real method.
  def hooked(owner, name, hook)
    on = true
    owner.prepend(Module.new do
      define_method(name) do |*arguments, **options, &block|
        original = -> { super(*arguments, **options, &block) }
        next original.call unless on

        on = false
        begin
          instance_exec(original, *arguments, &hook)
        ensure
          on = true
        end
      end
    end)
    yield
  ensure
    on = false
  end

  def linking(hook, &) = hooked(File.singleton_class, :link, hook, &)

  # A spec that a person saves while the export runs is kept (found by printfarm on #247).
  def test_a_spec_that_is_saved_while_the_export_runs_is_kept
    %w[tla cfg].each do |type|
      theirs = "spec/Passes.#{type}"
      FileUtils.mkdir_p("spec")
      File.write(theirs, "mine")
      err = refused

      assert_match(%r{\A#{theirs} exists already, and an export never writes over a spec\.}, err)
      assert_match(/^Next: change that file by hand\. .*--to tmp\/spec\.\z/, err)
      assert_equal "", removed(err)
      assert_equal "mine", File.read(theirs)
      # The .tla that this run had made by then stays, and is named.
      assert_equal type == "cfg", err.lines.first.end_with?(" This run made spec/Passes.tla, and left it there.\n")
      assert_equal ["spec/Passes.tla", theirs].uniq.sort, left
      FileUtils.rm_r("spec")
    end
  end

  SAVES = { "in place" => -> { File.write("spec/Passes.tla", "mine") },
            "by a rename" => -> { File.write("spec/theirs~", "mine") && File.rename("spec/theirs~", "spec/Passes.tla") } }.freeze

  # A person saves at the moment that `owner` and `name` give, and `hook` says. The file under the spec's name is theirs
  # (found by chirp and printfarm on #247). With `taken`, they have a .cfg already.
  def saved(owner, name, hook, taken: false)
    FileUtils.mkdir_p("spec")
    File.write("spec/Passes.cfg", "theirs") if taken
    err = hooked(owner, name, hook) { refused }

    assert_equal "mine", File.read("spec/Passes.tla")
    assert_equal ["spec/Passes.cfg", "spec/Passes.tla"].last(taken ? 2 : 1), left
    err
  ensure
    FileUtils.rm_rf("spec")
  end

  def test_a_spec_that_is_saved_just_before_this_run_makes_it_is_kept
    SAVES.each_value do |save|
      writing = ->(original, *) { save.call && original.call }
      naming = ->(original, *) { save.call && original.call }
      assert_match(%r{\Aspec/Passes\.tla exists already}, saved(File, :write, writing))
      assert_match(%r{\Aspec/Passes\.tla exists already}, saved(File.singleton_class, :link, naming))
    end
  end

  # A name that appeared before its text would be a file that someone could read, or save, half written.
  def test_a_name_appears_with_its_whole_text
    sizes = []
    linking(->(original, from, _) { sizes << File.size(from) && original.call }) { write }

    assert_equal %w[tla cfg].map { |type| File.size("spec/Passes.#{type}") }, sizes
  end

  # The .cfg is someone's, so the run ends once the .tla is there.
  def test_a_spec_that_is_saved_after_this_run_made_it_is_kept
    SAVES.each_value do |save|
      deleting = ->(original, *) { save.call && original.call }
      naming = ->(original, _, to) { to.end_with?(".cfg") && save.call; original.call }
      assert_match(/This run made spec\/Passes\.tla, and left it there\./, saved(File.singleton_class, :delete, deleting, taken: true))
      assert_match(/This run made spec\/Passes\.tla, and left it there\./, saved(File.singleton_class, :link, naming, taken: true))
    end
  end

  # Emptied, as an editor does before it writes, or with its end taken out by a person.
  def test_a_spec_that_was_cut_short_since_is_kept
    [0, 20].each do |size|
      FileUtils.mkdir_p("spec")
      File.write("spec/Passes.cfg", "theirs")
      err = linking(->(original, _, to) { to.end_with?(".cfg") && File.truncate("spec/Passes.tla", size); original.call }) { refused }

      assert_equal size, File.size("spec/Passes.tla")
      assert_match(/This run made/, err)
      FileUtils.rm_r("spec")
    end
  end

  def test_a_disk_that_is_full
    full = lambda do |type|
      lambda do |original, text|
        next original.call unless path.include?("Passes.#{type}")

        write(text[0, 20])
        flush
        raise Errno::ENOSPC
      end
    end
    err = hooked(File, :write, full.call("tla")) { refused }
    assert_equal [], left
    assert_equal "The spec can't be written: No space left on device.\nNext: correct that, and try again.", err

    err = hooked(File, :write, full.call("cfg")) { refused }
    assert_equal ["spec/Passes.tla"], left
    assert_match(/No space left on device\. This run made spec\/Passes\.tla, and left it there\.$/, err)
    # Trying the same again would be refused, so the next step names a folder where both files can be written.
    assert_equal "export tla Passes::Pass --to tmp/spec", err[/^Next: correct that, .*pnk (export .*)\.\z/, 1]
    assert_equal [], write("tmp/spec")
  end

  def test_a_folder_that_turns_read_only
    skip "root can write anywhere" if Process.uid.zero?
    opening = ->(original, name, *) { name.to_s.include?("Passes.cfg") && File.chmod(0o555, "spec"); original.call }
    err = hooked(File.singleton_class, :open, opening) { refused }
    File.chmod(0o755, "spec")

    assert_equal ["spec/Passes.tla"], left
    assert_match(/Permission denied.* This run made spec\/Passes\.tla, and left it there\.$/, err)
  end

  # The folder turns read-only once the text is there, so its file can't be removed either (#273). The first error stays the main one.
  def test_a_text_that_stays_beside_the_spec_is_named
    skip "root can write anywhere" if Process.uid.zero?
    %w[tla cfg].each do |type|
      err = linking(->(original, _, to) { to.end_with?(".#{type}") && File.chmod(0o555, "spec"); original.call }) { refused }
      File.chmod(0o755, "spec")
      stayed = left.grep(/\.new\z/)

      assert_equal 1, stayed.size
      assert_match(%r{\Aspec/Passes\.#{type}\.\h{16}\.new\z}, stayed.first)
      assert_match(/\AThe spec can't be written: Permission denied @ rb_file_s_link /, err)
      assert_includes err.lines.first, " This run couldn't remove #{stayed.first}: remove it by hand."
      assert_equal type == "cfg", err.include?("This run made spec/Passes.tla, and left it there.")
      assert_equal 1, err.scan("Next: ").size
      FileUtils.rm_r("spec")
    end
  end

  # What someone saved meanwhile is still what stops the run, and a spec that is whole is still written.
  def test_a_text_that_stays_hides_nothing_else
    stays = ->(original, file) { file.end_with?(".new") ? raise(Errno::EACCES) : original.call }
    FileUtils.mkdir_p("spec")
    File.write("spec/Passes.tla", "mine")
    err = hooked(File.singleton_class, :delete, stays) { refused }
    assert_equal "mine", File.read("spec/Passes.tla")
    assert_match(%r{\Aspec/Passes\.tla exists already, .* This run couldn't remove spec/Passes\.tla\.\h+\.new: remove it by hand\.$}, err)
    FileUtils.rm_r("spec")

    out = reported(hooked(File.singleton_class, :delete, stays) { write })
    assert_match(%r{\ACreated .*\nThis run couldn't remove spec/Passes\.tla\.\h+\.new and spec/Passes\.cfg\.\h+\.new: remove them by hand\.\nNext: }, out)
  end

  # A text that is gone by then didn't stay.
  def test_a_text_that_someone_else_removed_is_not_named
    out = reported(hooked(File.singleton_class, :delete, ->(original, file) { File.unlink(file) && original.call }) { write })

    assert_match(/\ACreated /, out)
    refute_includes out, "couldn't remove"
  end

  # Runs the block right after the file of this type got its name.
  def once_made(type, code, &)
    linking(->(original, _, to) { original.call.tap { code.call(to) if to.end_with?(".#{type}") } }, &)
  end

  # "Created" is only said of files that are there (found by chirp on #339).
  def test_a_spec_that_is_removed_while_the_export_runs_is_not_called_created
    both = "spec/Passes.tla and spec/Passes.cfg"
    { ["cfg", "removed"] => [both, ->(_) { FileUtils.rm_rf("spec") }], ["cfg", "moved"] => [both, ->(_) { File.rename("spec", "moved") }],
      ["cfg", "unlinked"] => ["spec/Passes.cfg", ->(to) { File.unlink(to) }], ["tla", "removed"] => ["", ->(_) { FileUtils.rm_rf("spec") }],
      ["cfg", "replaced"] => [both, ->(_) { FileUtils.rm_rf("spec") && File.write("spec", "mine") }] }.each do |(type, how), (gone, code)|
      err = once_made(type, code) { refused }

      assert_match(/\AThe spec can't be written: No such file or directory.*#{Regexp.escape(gone)}\./, err, how)
      refute_includes err, "couldn't remove"
      # What this run left there is named, and only that.
      assert_equal files.include?("spec/Passes.tla"), err.include?("This run made spec/Passes.tla, and left it there."), how
      assert_equal files.include?("spec/Passes.tla"), err.include?("write both files in a folder"), how
      assert_equal 1, err.scan("Next: ").size
    ensure
      %w[spec moved].each { |one| FileUtils.rm_rf(one) }
    end
  end

  # Files in a folder that turned unreadable are still there (found by tickoff on #364).
  def test_a_spec_in_a_folder_that_is_locked_while_the_export_runs_is_not_called_gone
    skip "root can look in every folder" if Process.uid.zero?
    locking = ->(_) { File.chmod(0o600, "spec") }
    out = reported(once_made("cfg", locking) { write })
    File.chmod(0o755, "spec")

    assert_match(/\ACreated spec\/Passes\.tla and spec\/Passes\.cfg\./, out)
    assert_equal ["spec/Passes.cfg", "spec/Passes.tla"], files

    # What this run left there is named, also when nobody can look at it.
    FileUtils.rm_r("spec")
    err = once_made("tla", locking) { refused }
    File.chmod(0o755, "spec")
    assert_equal ["spec/Passes.tla"], files
    assert_match(/\AThe spec can't be written: Permission denied .*This run made spec\/Passes\.tla, and left it there\./, err)
  end

  # It never writes in place instead.
  def test_a_disk_without_hard_links
    [Errno::ENOTSUP, Errno::EPERM].each do |error|
      err = linking(->(*) { raise error }) { refused }

      assert_equal [], left
      assert_match(/\AThe spec can't be written: spec is on a disk that can't make hard links/, err)
      assert_match(/^Next: .*--to FOLDER/, err)
    end
  end

  # The twin of each case above: nothing in the way, and both files are there, whole, with nothing beside them.
  def test_nothing_in_the_way
    out = reported(write)

    assert_equal [TLA, CFG], %w[tla cfg].map { |type| File.read("spec/Passes.#{type}") }
    assert_equal ["spec/Passes.cfg", "spec/Passes.tla"], left
    assert_match(/\ACreated spec\/Passes\.tla and spec\/Passes\.cfg\. .*\nNext: read spec\/Passes\.tla/, out)
  end
end
