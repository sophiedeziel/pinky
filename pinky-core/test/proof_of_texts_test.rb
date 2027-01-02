# frozen_string_literal: true

require "minitest/autorun"
require "timeout"
require "pinky/internal/proof"
require_relative "support/claims"

# Rules about texts, proved as in ProofTest. In a file of their own, so that the two run at the same time.
class ProofOfTextsTest < Minitest::Test
  include Claims

  # chirp's first rule: a post has at most 280 characters.
  module Posts
    extend Pinky::BoundedContext
    exposes :write, :edit

    class Written < Pinky::Event
      field :text, String
      field :author, Pinky::Id
    end

    class Edited < Pinky::Event
      field :text, String
    end

    class Post < Pinky::Aggregate
      field :text, String
      field :author, Pinky::Id
      field :edits, Integer, min: 0
      invariant("a post has 1 to 280 characters") { |post| !post.text.empty? && post.text.length <= 280 }
      invariant("a post is never about spam") { |post| !post.text.include?("spam") }

      evolve do
        creates(Written) { |event| new(text: event.text, author: event.author, edits: 0) }
        on(Edited) { |post, event| post.with(text: event.text, edits: post.edits + 1) }
      end
    end

    class Write < Pinky::Operation
      creates Post
      emits Written
      input do
        field :text, String
        field :author, Pinky::Id
      end
      requires("the text fits", refusal: :too_long) { |input| input.text.size.between?(1, 280) }
      def decide(input) = [Written.new(text: input.text, author: input.author)]
    end

    class Edit < Pinky::Operation
      changes Post
      emits Edited
      input { field :text, String }
      requires("the text isn't blank", refusal: :blank) { |_post, input| !input.text.empty? }
      requires("the text is not too long", refusal: :too_long) { |_post, input| input.text.length <= 281 }
      ensures("the author stays") { |before, after, _input| before.author == after.author }
      def decide(_post, input) = [Edited.new(text: input.text)]
    end
  end

  def test_the_words_of_a_finding_are_for_a_person
    post = Posts.const_get(:Post).new(text: "a" * 41, author: nobody(0), edits: 2)

    assert_equal "#<ProofOfTextsTest::Posts::Post text: \"#{"a" * 40}\"… (41 characters), author: an id that names no aggregate, edits: 2>",
                 words(post, {}).state
    assert_equal ["nothing", "{}", "{text: \"#{"a" * 40}\"}"], [words(nil, {}).state, words(nil, {}).input, words(nil, { text: "a" * 40 }).input]
  end

  def test_the_words_of_a_text_in_any_encoding
    ["\xFF".b * 41, ("é" * 41).encode("UTF-16LE")].each do |text|
      assert_match(/… \(41 characters\)}\z/, words(nil, { text: }).input)
    end
  end

  def test_the_length_of_a_text_is_followed
    write, edit = claim(Posts, "a post has 1 to 280 characters").steps

    assert write.proved?
    assert_equal ["a" * 281], edit.findings.map { |finding| finding.input[:text] }
    assert_equal [:counterexample], edit.findings.map(&:kind)
    assert_equal :violation, edit.findings.first.run.replay.last.verdict
  end

  # The tasks of tickoff's app below, on their own: a test about a title has no need to prove its projects too.
  def self.tasks(title:)
    Module.new do
      extend Pinky::BoundedContext
      exposes :add_task, :rename_task, :file_task
      class_exec(&ProofOfTextsTest.tasks_of(title))
    end
  end

  def self.tasks_of(title)
    proc do
      added = const_set(:TaskAdded, Class.new(Pinky::Event) { field :title, String })
      retitled = const_set(:TaskRenamed, Class.new(Pinky::Event) { field :title, String })
      filed = const_set(:TaskFiled, Class.new(Pinky::Event) { field :list, String })

      task = const_set(:Task, Class.new(Pinky::Aggregate) {
        field :title, String
        field :list, String
        invariant("a task has a title", refusal: :blank) { |t| t.title.strip != "" }
        invariant("a task is in a list that exists") { |t| t.list == "today" || t.list == "later" }
        evolve do
          creates(added) { |event| new(title: event.title, list: "today") }
          on(retitled) { |t, event| t.with(title: event.title) }
          on(filed) { |t, event| t.with(list: event.list) }
        end
      })

      const_set(:AddTask, Class.new(Pinky::Operation) {
        creates task
        emits added
        input { field :title, String }
        requires("the task has a title", refusal: :blank) { |i| i.title.strip != "" }
        define_method(:decide) { |input| [added.new(title: input.title)] }
      })
      const_set(:RenameTask, Class.new(Pinky::Operation) {
        changes task
        emits retitled
        input { field :title, String }
        requires("the task has a title", refusal: :blank, &title)
        define_method(:decide) { |_task, input| [retitled.new(title: input.title)] }
      })
      const_set(:FileTask, Class.new(Pinky::Operation) {
        changes task
        emits filed
        input { field :list, String }
        requires("the list exists", refusal: :no_list) { |_, i| %w[today later].include?(i.list) }
        define_method(:decide) { |_task, input| [filed.new(list: input.list)] }
      })
    end
  end

  # tickoff's rules, written as a beginner writes them (#82): 0 of its 6 were proved. `title` and `delete` replace the
  # guards that a test is about.
  def self.todo(title: proc { |_task, i| i.title.strip != "" }, delete: proc { |project| project.kind != "inbox" })
    Module.new do
      extend Pinky::BoundedContext
      exposes :start_inbox, :create_project, :rename_project, :delete_project, :add_task, :rename_task, :file_task
      made = const_set(:ProjectMade, Class.new(Pinky::Event) { field :name, String; field :kind, String })
      renamed = const_set(:ProjectRenamed, Class.new(Pinky::Event) { field :name, String })
      deleted = const_set(:ProjectDeleted, Class.new(Pinky::Event))

      project = const_set(:Project, Class.new(Pinky::Aggregate) {
        field :name, String
        field :kind, String
        field :deleted, Integer, min: 0, max: 1
        invariant("a project has a name") { |p| p.name.strip != "" }
        invariant("a project is an inbox or a list") { |p| %w[inbox list].include?(p.kind) }
        invariant("the inbox is never deleted", refusal: :inbox) { |p| !(p.kind == "inbox" && p.deleted == 1) }
        invariant("the inbox keeps its name") { |p| "inbox" != p.kind || p.name == "Inbox" }
        evolve do
          creates(made) { |event| new(name: event.name, kind: event.kind, deleted: 0) }
          on(renamed) { |p, event| p.with(name: event.name) }
          on(deleted) { |p, _| p.with(deleted: 1) }
        end
      })

      const_set(:StartInbox, Class.new(Pinky::Operation) {
        creates project
        emits made
        define_method(:decide) { |_input| [made.new(name: "Inbox", kind: "inbox")] }
      })
      const_set(:CreateProject, Class.new(Pinky::Operation) {
        creates project
        emits made
        input { field :name, String }
        requires("the project has a name", refusal: :no_name) { |i| !i.name.strip.empty? }
        define_method(:decide) { |input| [made.new(name: input.name, kind: "list")] }
      })
      const_set(:RenameProject, Class.new(Pinky::Operation) {
        changes project
        emits renamed
        input { field :name, String }
        requires("the project has a name", refusal: :no_name) { |_, i| i.name.strip != "" }
        requires("it isn't the inbox", refusal: :inbox) { |p, _| p.kind != "inbox" }
        define_method(:decide) { |_project, input| [renamed.new(name: input.name)] }
      })
      const_set(:DeleteProject, Class.new(Pinky::Operation) {
        changes project
        emits deleted
        requires("it isn't the inbox", refusal: :inbox, &delete)
        define_method(:decide) { |_project, _input| [deleted.new] }
      })
      class_exec(&ProofOfTextsTest.tasks_of(title))
    end
  end
  TODO = todo

  def test_the_rules_of_a_beginner_are_proved_as_written
    all = claims(TODO)

    assert_equal [6, []], [all.size, all.reject(&:proved?).map { |claim| claim.rule.sentence }]
  end

  def test_a_text_guard_that_is_too_weak_gives_a_counterexample
    {
      { delete: proc { |project| project.kind != "Inbox" } } => ["the inbox is never deleted", {}],
      { title: proc { |_, i| !i.title.empty? } } => ["a task has a title", { title: " " }],
      { title: proc { |_, i| i.title.strip != "" || i.title == "\t\t" } } => ["a task has a title", { title: "\t\t" }]
    }.each do |guards, (sentence, input)|
      claim = claim(self.class.todo(**guards), sentence)
      finding = findings(claim).first # The search gives no "later", so from there it is unconfirmed.

      refute claim.proved?
      assert_equal [:counterexample, input], [finding.kind, finding.input]
      assert_equal :violation, finding.run.replay.last.verdict
    end
  end

  # storefront's "an item has a name" (#135). `guard` is the one the operation has.
  def self.named(guard)
    Module.new do
      extend Pinky::BoundedContext
      exposes :add_item
      added = const_set(:ItemAdded, Class.new(Pinky::Event) { field :name, String })
      item = const_set(:Item, Class.new(Pinky::Aggregate) {
        field :name, String
        invariant("an item has a name") { |i| !i.name.match?(/\A[[:space:]]*\z/) }
        evolve { creates(added) { |event| new(name: event.name) } }
      })
      const_set(:AddItem, Class.new(Pinky::Operation) {
        creates item
        emits added
        input { field :name, String }
        requires("the item has a name", refusal: :no_name, &guard)
        define_method(:decide) { |input| [added.new(name: input.name)] }
      })
    end
  end

  def test_a_name_of_unicode_spaces_is_refused_and_the_rule_is_proved
    claim = claim(self.class.named(proc { |i| !i.name.match?(/\A[[:space:]]*\z/) }), "an item has a name")

    assert_predicate claim, :proved?
  end

  # `strip` leaves a no-break space, and takes the NUL, which the pattern doesn't count: neither is the other.
  def test_a_guard_with_strip_lets_a_name_of_no_break_spaces_pass
    finding = findings(claim(self.class.named(proc { |i| !i.name.strip.empty? }), "an item has a name")).first

    assert_equal :counterexample, finding.kind
    assert_match(/\A[[:space:]]+\z/, finding.input[:name])
    assert_equal :violation, finding.run.replay.last.verdict
  end

  # A pattern whose `timeout` isn't Regexp's: String#match? never calls it, so the proof must not either.
  class ImportPattern < Regexp
    include Timeout
  end

  def test_a_pattern_with_a_timeout_of_its_own_is_matched_as_ruby_matches_it
    pattern = ImportPattern.new('\A[[:space:]]*\z')
    [->(text) { text }, ->(text) { text.strip }].each do |of|
      flag = lambda do |text|
        next 0 if text.empty?

        of.call(text).match?(pattern) ? 1 : 0
      rescue StandardError
        0
      end
      claim = claim(flagged(flag), "no flagged records")

      refute claim.proved?
      assert_equal :violation, findings(claim).first.run.replay.last.verdict
    end
  end

  def flagged(flag)
    Module.new do
      extend Pinky::BoundedContext
      exposes :write
      written = const_set(:Written, Class.new(Pinky::Event) { field :flag, Integer })
      note = const_set(:Note, Class.new(Pinky::Aggregate) {
        field :flag, Integer
        invariant("no flagged records") { |n| n.flag == 0 }
        evolve { creates(written) { |event| new(flag: event.flag) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) {
        creates note
        emits written
        input { field :text, String }
        define_method(:decide) { |input| [written.new(flag: flag.call(input.text))] }
      })
    end
  end

  # tickoff's way: the title is trimmed before it is stored, and the check asks what will be stored.
  module Trimmed
    extend Pinky::BoundedContext
    exposes :add, :rename

    class Added < Pinky::Event
      field :title, String
    end

    class Renamed < Pinky::Event
      field :title, String
    end

    class Task < Pinky::Aggregate
      field :title, String
      invariant("a task has a title") { |task| !task.title.match?(/\A[[:space:]]*\z/) }
      evolve do
        creates(Added) { |event| new(title: event.title) }
        on(Renamed) { |task, event| task.with(title: event.title) }
      end
    end

    class Add < Pinky::Operation
      creates Task
      emits Added
      input { field :title, String }
      requires("the task has a title", refusal: :blank) { |input| !input.title.strip.match?(/\A[[:space:]]*\z/) }
      def decide(input) = [Added.new(title: input.title.strip)]
    end

    class Rename < Pinky::Operation
      changes Task
      emits Renamed
      input { field :title, String }
      requires("the task has a title", refusal: :blank) { |_, input| !input.title.strip.match?(/\A[[:space:]]*\z/) }
      def decide(_task, input) = [Renamed.new(title: input.title.strip)]
    end
  end

  def test_a_title_trimmed_before_it_is_stored_is_proved_not_blank
    assert_predicate claim(Trimmed, "a task has a title"), :proved?
    Pinky.from_empty do
      ["\u00A0", "\0\u3000", "\u2003 \0"].each { |title| refute_predicate Trimmed.add(title:), :ok?, title.dump }
    end
  end

  # The check asks about the title as it came, and the trimmed one is stored: a NUL passes the check and is stored as "".
  def test_a_check_that_disagrees_with_the_trim_is_found
    mod = self.class.tasks(title: proc { |_, i| !i.title.match?(/\A[[:space:]]*\z/) })
    retitled = mod.const_get(:TaskRenamed)
    mod.const_get(:RenameTask).class_eval do
      remove_method(:decide)
      define_method(:decide) { |_task, input| [retitled.new(title: input.title.strip)] }
    end
    claim = claim(mod, "a task has a title")

    refute claim.proved?
    assert_equal "", findings(claim).first.input[:title].strip
  end

  # Each blank character doubled is listed, and two different ones still break the rule, as " \t" does.
  def test_a_finding_that_needs_two_different_blank_characters_is_played
    doubled = ["\0", "\t", "\n", "\v", "\f", "\r", " "].map { |one| one * 2 }
    rules = {
      "a blank title of two is doubled" => proc { |t| t.title.length != 2 || !t.title.strip.empty? || doubled.include?(t.title) },
      # Only a NUL with a space breaks this one.
      "a blank title of two is spaces or NULs" => proc { |t| t.title.length != 2 || !t.title.strip.empty? || t.title.match?(/\A[[:space:]]*\z/) || t.title == "\0\0" }
    }
    rules.each do |sentence, rule|
      mod = self.class.tasks(title: proc { |_, i| !i.title.empty? })
      mod.const_get(:Task).invariant(sentence, &rule)
      finding = findings(claim(mod, sentence)).first

      assert_equal :counterexample, finding.kind, sentence
      assert_equal :violation, finding.run.replay.last.verdict
    end
  end

  # Only a NUL, which `strip` takes, before a space that it leaves, is blank after `strip` and in no other way.
  def test_a_finding_that_needs_spaces_that_only_strip_uncovers_is_played
    mod = self.class.tasks(title: proc { |_, i| !i.title.empty? })
    mod.const_get(:Task).invariant("a title is never a space in a shell") do |t|
      !t.title.strip.match?(/\A[[:space:]]*\z/) || t.title.strip.empty? || t.title.match?(/\A[[:space:]]*\z/)
    end
    finding = findings(claim(mod, "a title is never a space in a shell")).first

    assert_equal :counterexample, finding.kind
    assert_equal "\0\u00A0", finding.input[:title]
  end

  # Every text that would play the path is one that the rule names, so nothing can be played (#130).
  module Notes
    extend Pinky::BoundedContext
    exposes :write
    ONE = ["\0", "\t", "\n", "\v", "\f", "\r", " "].freeze

    class Written < Pinky::Event
      field :text, String
    end

    class Note < Pinky::Aggregate
      field :text, String
      invariant("a one-character note says something") { |n| n.text.length != 1 || !n.text.strip.empty? || ONE.include?(n.text) }
      evolve { creates(Written) { |event| new(text: event.text) } }
    end

    class Write < Pinky::Operation
      creates Note
      emits Written
      input { field :text, String }
      def decide(input) = [Written.new(text: input.text)]
    end
  end

  def test_a_rule_that_lists_every_blank_text_of_one_character_is_no_fault_in_pinky
    claim = claim(Notes, "a one-character note says something")

    refute claim.proved?
    assert_empty findings(claim)
    assert_match(/compares a text with so many known ones.*there may be none, at .*Write\.\nNext: compare the text with fewer/m,
                 claim.steps.flat_map(&:gaps).fetch(0).message)
  end

  # The path asks only `strip`, so any text that `strip` takes will do, whatever the pattern of spaces says of it.
  def test_a_text_that_only_strip_is_asked_about_is_made_whatever_the_pattern_says
    %W[\0 \u0020].each do |listed|
      mod = self.class.tasks(title: proc { |_, i| !i.title.empty? })
      mod.const_get(:Task).invariant("a short title says something") { |t| t.title.length != 1 || t.title.strip != "" || t.title == listed }
      finding = findings(claim(mod, "a short title says something")).first

      assert_equal 1, finding.input[:title].length
      refute_equal listed, finding.input[:title]
    end
  end

  # Join is only a part of a flow, and the run has the text that the solver found.
  module Members
    extend Pinky::BoundedContext
    exposes :sign_up
    exposes :join, to: :flows

    class Joined < Pinky::Event
      field :name, String
    end

    class Member < Pinky::Aggregate
      field :name, String
      invariant("nobody is called admin") { |member| member.name != "admin" }
      evolve { creates(Joined) { |event| new(name: event.name) } }
    end

    class Join < Pinky::Operation
      creates Member
      emits Joined
      input { field :name, String }
      def decide(input) = [Joined.new(name: input.name)]
    end

    class SignUp < Pinky::Flow
      part Join
    end
  end

  def test_a_known_text_that_breaks_a_rule_through_a_flow_is_a_counterexample
    finding = findings(claim(Members, "nobody is called admin")).first

    assert_equal [:counterexample, { name: "admin" }], [finding.kind, finding.input]
    assert_equal :violation, finding.run.replay.last.verdict
  end

  # The solver leaves the text open, and the one that is made must take the same path.
  def test_a_finding_with_a_text_that_the_code_does_not_know_is_played_with_one
    known = %w[a b c]
    guard = proc { |_, i| i.title.strip != "" && !known.include?(i.title) }
    mod = self.class.tasks(title: guard)
    mod.const_get(:Task).invariant("a title is known") { |t| known.include?(t.title) || t.title.length > 1 }
    finding = findings(claim(mod, "a title is known")).find { |one| one.input[:title].length == 1 }

    refute_nil finding
    refute_includes [*known, " "], finding.input[:title]
  end

  # The search reached the state, whatever its text says.
  module Drafts
    extend Pinky::BoundedContext
    exposes :start, :count

    class Started < Pinky::Event
      field :title, String
    end

    class Counted < Pinky::Event
      field :words, Integer
    end

    class Draft < Pinky::Aggregate
      field :title, String
      field :words, Integer
      invariant("never 40 words") { |draft| draft.words != 40 }

      evolve do
        creates(Started) { |event| new(title: event.title, words: 0) }
        on(Counted) { |draft, event| draft.with(words: event.words) }
      end
    end

    class Start < Pinky::Operation
      creates Draft
      emits Started
      def decide(_input) = [Started.new(title: "Draft")]
    end

    class Count < Pinky::Operation
      changes Draft
      emits Counted
      input { field :words, Integer }
      def decide(_draft, input) = [Counted.new(words: input.words)]
    end
  end

  def test_a_reached_state_with_any_text_gives_a_counterexample
    finding = findings(claim(Drafts, "never 40 words")).first

    assert_equal [:counterexample, "Draft", { words: 40 }], [finding.kind, finding.state.title, finding.input]
  end

  def test_an_id_is_followed
    assert every_step_proved?(claim(Posts, "the author stays"))
  end

  def test_the_characters_of_a_text_are_not
    refute_proved claim(Posts, "a post is never about spam"), "String#include? can't be translated"
  end
end
