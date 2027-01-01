# frozen_string_literal: true

require "minitest/autorun"
require "open3"
require_relative "support/programs"

# Pinky's revision, which a saved result of pnk spec counts for (#180). It is established from the files, never from what a gem says:
# one change, one file that Git doesn't track, or one that it ignores, and there is none.
class BuildTest < Minitest::Test
  include Programs

  FIRST = { "pinky-core" => "pinky.rb", "pinky-cli" => "pinky-cli.rb", "pinky-tla" => "pinky-tla.rb" }.freeze

  def git(*arguments)
    out, status = Open3.capture2e({ "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_NOSYSTEM" => "1" }, "git", "-C", @root, *arguments)
    assert status.success?, out
    out
  end

  # A checkout of Pinky, with the first file of each library committed.
  def checkout
    @root = path("pinky")
    FIRST.each { |library, file| write("pinky/#{library}/lib/#{file}", "# #{library}\n") }
    write("pinky/.gitignore", "*.log\n")
    git("init", "-q")
    git("add", ".")
    git("-c", "user.name=Pinky", "-c", "user.email=pinky@example.com", "commit", "-qm", "Pinky")
    @root
  end

  def loaded(root = @root) = FIRST.map { |library, file| File.join(root, library, "lib", file) }
  def revision(loaded = self.loaded) = TLA::Build.revision(root: @root, loaded:)

  def test_an_unchanged_checkout_has_the_revision_of_its_commit
    checkout

    assert_equal git("rev-parse", "HEAD").strip, revision
    # pinky-cli runs only with pnk.
    assert_equal git("rev-parse", "HEAD").strip, revision(loaded.reject { |file| file.include?("pinky-cli") })
  end

  def test_a_change_in_the_checkout_leaves_no_revision
    { "a changed file" => ["pinky-tla/lib/pinky-tla.rb", "# patched\n"], "a file that Git doesn't track" => ["pinky-core/lib/pinky/extra.rb", "# extra\n"],
      "a file that Git ignores" => ["pinky-tla/lib/checked.log", "x\n"] }.each do |what, (file, text)|
      checkout
      write("pinky/#{file}", text)

      assert_nil revision, what
      FileUtils.remove_entry(@root)
    end
  end

  def test_a_library_from_elsewhere_leaves_no_revision
    checkout
    other = loaded(path("elsewhere"))

    assert_nil revision([loaded.first, *other.drop(1)])
    assert_nil revision(loaded.reject { |file| file.include?("pinky-core") })
  end

  # #180, decided: RubyGems never lets a version be used twice, so a release stands for one set of files.
  def test_a_release_installed_as_gems_has_its_version
    installed = FIRST.map { |library, file| write("gems/#{library}-0.1.0/lib/#{file}", "# #{library}\n") }
    @root = path("gems")

    assert_equal "0.1.0", TLA::Build.revision(root: @root, loaded: installed, version: "0.1.0")
    # pinky-cli runs only with pnk.
    assert_equal "0.1.0", TLA::Build.revision(root: @root, loaded: installed.reject { |file| file.include?("pinky-cli") }, version: "0.1.0")
  end

  # A .dev version names no release, and two gems of it can differ. A library of another version, or from elsewhere, doesn't come from the release.
  def test_a_gem_that_isnt_the_release_has_no_revision
    installed = FIRST.map { |library, file| write("gems/#{library}-0.1.0.dev/lib/#{file}", "# #{library}\n") }
    @root = path("gems")

    assert_nil TLA::Build.revision(root: @root, loaded: installed, version: "0.1.0.dev")
    released = FIRST.map { |library, file| write("gems/#{library}-0.1.0/lib/#{file}", "# #{library}\n") }
    assert_nil TLA::Build.revision(root: @root, loaded: [released.first, write("gems/pinky-cli-0.1.1/lib/pinky-cli.rb", "#\n"), released.last], version: "0.1.0")
    assert_nil TLA::Build.revision(root: @root, loaded: [released.first, write("elsewhere/lib/pinky-tla.rb", "#\n")], version: "0.1.0")
    # A checkout of a release with a change in it has none either: the version stands for the files of the release only.
    checkout
    write("pinky/pinky-tla/lib/pinky-tla.rb", "# patched\n")
    assert_nil TLA::Build.revision(root: @root, loaded:, version: "0.1.0")
  end

  def test_files_without_git_have_no_revision
    @root = path("pinky")
    FIRST.each { |library, file| write("pinky/#{library}/lib/#{file}", "# #{library}\n") }

    assert_nil revision
  end
end
