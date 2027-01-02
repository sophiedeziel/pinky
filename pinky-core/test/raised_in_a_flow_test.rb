# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/claims"

# A creation that only a flow calls, and an error that it raises for some inputs and that something else in the flow can
# raise too (#169). The finding says where it was raised, and it is never dropped: the call goes wrong whoever raises.
class RaisedInAFlowTest < Minitest::Test
  include Claims

  SEARCH = Pinky::Internal::Search::BOUNDS.with(steps: 2)
  INDUCTION = Pinky::Internal::Proof::Induction
  NEVER = ->(_tier) { false }

  # Go has a part Early, which reads, and a part Make, which creates. `early`, `make` and `rule` say for which tiers each
  # raises, and `parts` lists the parts. The search doesn't try 19.
  def shop(early: NEVER, make: NEVER, rule: nil, parts: %i[Early Make], renames: {}, accept: {}, late: false, alone: false)
    mod = Module.new do
      extend Pinky::BoundedContext
      exposes :open, (alone ? :make : :go), *(:open_late if late)
      opened = const_set(:Opened, Class.new(Pinky::Event) { field :n, Integer })
      made = const_set(:Made, Class.new(Pinky::Event) { field :tier, Integer })
      account = const_set(:Account, Class.new(Pinky::Aggregate) { field :n, Integer; evolve { creates(opened) { |event| new(n: event.n) } } })
      receipt = const_set(:Receipt, Class.new(Pinky::Aggregate) {
        field :tier, Integer
        invariant("a small tier", **accept) { |one| one.tier <= 1000 }
        evolve { creates(made) { |event| new(tier: event.tier) } }
      })
      { Open: 0, OpenLate: 1 }.each do |name, n|
        const_set(name, Class.new(Pinky::Operation) { creates account; emits opened; define_method(:decide) { |_| [opened.new(n:)] } })
      end
      const_set(:Zero, Class.new(Pinky::Operation) { reads account; answers :n })
      const_set(:Early, Class.new(Pinky::Operation) {
        reads account
        answers :n
        input { field :tier, Integer, min: 0, max: 100 }
        requires("a known tier", refusal: :unknown) { |one, input| early.call(*[input.tier, one].first(early.arity)) ? raise(ArgumentError, "retired tier") : true }
      })
      const_set(:Make, Class.new(Pinky::Operation) {
        creates receipt
        emits made
        input { field :tier, Integer, min: 0, max: 100 }
        define_method(:decide) { |input| make.call(input.tier) ? raise(ArgumentError, "retired tier") : [made.new(tier: input.tier)] }
      })
      home = self
      const_set(:Go, Class.new(Pinky::Flow) {
        parts.each_with_index { |name, at| part(home.const_get(name), **renames.fetch(at, {})) }
        ensures("the tier is known") { |_, _, input| rule.call(input.tier) ? raise(ArgumentError, "retired tier") : true } if rule
      })
    end
    self.class.const_set("Shop#{mod.object_id}", mod)
  end

  def check(mod, bounds: SEARCH)
    result = Pinky::Internal::Proof.run(mod, bounds:)
    level = result.levels.rules.find { |one| one.on == mod.const_get(:Receipt) }
    [level, findings(result.claims.find { |one| one.on == level.on })]
  end

  def called(finding) = finding.run.steps.map { |step| step.operation.name.split("::").last }

  # Whether a call of the flow raises in the operation's own decide, in plain Ruby.
  def own_error?(mod, tier)
    Pinky.from_empty do
      mod.go(account_id: mod.open.value[:account_id], tier:)
      false
    rescue ArgumentError => e
      e.backtrace_locations.any? { |line| line.base_label == "decide" }
    end
  end

  def assert_raised(where, finding)
    assert_equal :counterexample, finding.kind
    assert_match(/\A\S+::Go raised ArgumentError: retired tier\.\nIt was raised #{where}\. \S+::Make raises the same error when it creates with \{tier: 19\}\.\n(Not every run was tried: [^\n]+\n)?Next: /, finding.message)
  end

  def test_an_error_of_the_operation_itself_is_filed_as_its_own
    level, found = check(shop(make: ->(tier) { tier == 19 }))

    assert_equal [:runtime, [:counterexample], 19], [level.level, found.map(&:kind), found.first.input[:tier]]
    assert_match(/\A\S+::Make raised ArgumentError: retired tier\.\nNext: /, found.first.message)
  end

  def test_an_error_of_an_earlier_part_names_that_part
    mod = shop(early: ->(tier) { tier == 19 }, make: ->(tier) { tier == 19 })
    level, found = check(mod)

    assert_equal [:runtime, 1], [level.level, found.size]
    assert_raised(/in \S+::Early, part 1 of \S+::Go, before \S+::Make ran/, found.first)
    # The shortest run that shows it, though the looking went on.
    assert_equal %w[Open Go], called(found.first)
  end

  # An app may raise Pinky's own error too. Its message is its own, and has no next step here.
  def test_a_violation_that_an_earlier_part_raises_names_that_part
    raises = ->(tier) { tier == 19 && raise(Pinky::Violation, "retired tier") }
    _, found = check(shop(early: raises, make: raises))

    assert_equal [:counterexample], found.map(&:kind)
    assert_match(/\Aretired tier\nIt was raised in \S+::Early, part 1 of \S+::Go, before \S+::Make ran\. \S+::Make raises the same error [^\n]+\z/, found.first.message)
  end

  # The issue's own case. If the run were dropped, the rule would pass at the level that the app accepts, and the call
  # would still fail.
  def test_an_accepted_level_doesnt_let_an_error_of_an_earlier_part_pass
    accept = { accept: :searched, because: "enough here" }
    level, = check(shop(early: ->(tier) { tier == 19 }, make: ->(tier) { tier == 19 }, accept:))
    twin, = check(shop(accept:))

    assert_equal [:runtime, false], [level.level, level.pass?]
    assert_equal [:proved, true], [twin.level, twin.pass?]
  end

  # Z3 picks 19, the one tier at which the earlier part raises first. The operation itself raises at every other.
  def test_an_earlier_part_that_raises_at_the_input_found_hides_no_error_of_the_operation
    mod = shop(early: ->(tier) { tier == 19 }, make: ->(tier) { tier >= 19 && tier < 100 })
    level, found = check(mod)
    twin, alone = check(shop(make: ->(tier) { tier >= 19 && tier < 100 }))

    assert_equal [false, true], [19, 20].map { |tier| own_error?(mod, tier) }
    assert_equal [[:runtime, false], [:counterexample]], [[level.level, level.pass?], found.map(&:kind)]
    assert_raised(/in \S+::Early, part 1 of \S+::Go, before \S+::Make ran/, found.first)
    assert_equal [[:runtime, false], [:counterexample]], [[twin.level, twin.pass?], alone.map(&:kind)]
    assert_match(/::Make raised/, alone.first.message)
  end

  # Two paths of the operation raise: at 19 the earlier part comes first, and at 40 nothing does.
  def test_a_run_in_which_the_operation_itself_raises_is_the_one_that_is_shown
    level, found = check(shop(early: ->(tier) { tier == 19 }, make: ->(tier) { [19, 40].any? { |one| tier == one } }))

    assert_equal [:runtime, 1, 40], [level.level, found.size, found.first.input[:tier]]
    assert_match(/\A\S+::Make raised/, found.first.message)
  end

  def test_an_error_of_the_flows_own_rule_blames_no_part
    parts = { renames: { 1 => { tier: :n } } } # Make is given 0, what Early answers.
    _, found = check(shop(make: ->(tier) { tier == 19 }, rule: ->(_) { true }, **parts))
    _, twin = check(shop(make: ->(tier) { tier == 19 }, rule: NEVER, **parts))

    assert_raised(/as \S+::Go checked its own rules, after all its parts ran/, found.first)
    refute_match(/Early|part \d/, found.first.message)
    assert_equal [:unconfirmed], twin.map(&:kind)
  end

  # An app can give the flow's input a check of its own, which runs before any part.
  def test_an_error_of_the_flows_input_check_blames_no_part
    raises = ->(tier) { tier == 19 }
    own_check = lambda do |fails|
      shop(make: raises).tap do |mod|
        mod.const_get(:Go).plan.input.define_singleton_method(:judge) do |values|
          raise ArgumentError, "retired tier" if fails.call(values[:tier])

          super(values)
        end
      end
    end
    _, found = check(own_check.call(raises))
    _, twin = check(own_check.call(NEVER))

    assert_raised(/as \S+::Go judged its input, before any part ran/, found.first)
    refute_match(/Early|part \d/, found.first.message)
    assert_match(/\A\S+::Make raised/, twin.first.message)
  end

  # Early is there twice, and only the second one is given the tier that it raises for.
  def test_a_part_that_is_used_twice_is_told_by_its_place
    parts = %i[Early Early Make]
    raises = ->(tier) { tier == 19 }
    _, second = check(shop(early: raises, make: raises, parts:, renames: { 0 => { tier: :other, n: :m } }))
    _, first = check(shop(early: raises, make: raises, parts:, renames: { 1 => { tier: :other, n: :m } }))

    assert_raised(/in \S+::Early, part 2 of \S+::Go, before \S+::Make ran/, second.first)
    assert_raised(/in \S+::Early, part 1 of \S+::Go, before \S+::Make ran/, first.first)
  end

  # Whichever of the two raises, it is the operation that is judged.
  def test_the_operation_used_twice_raises_as_itself
    _, found = check(shop(make: ->(tier) { tier == 19 }, parts: %i[Early Make Make], renames: { 1 => { tier: :n, receipt_id: :other_id } }))

    assert_equal [:counterexample], found.map(&:kind)
    assert_match(/\A\S+::Make raised/, found.first.message)
  end

  # Zero answers 0, which the operation is given, and the caller's tier goes to the last part.
  def test_a_part_after_the_operation_is_said_to_come_after_it
    parts = { parts: %i[Zero Make Early], renames: { 1 => { tier: :n }, 2 => { n: :m } } }
    _, found = check(shop(early: ->(tier) { tier == 100 }, make: ->(tier) { tier == 19 }, **parts))
    _, twin = check(shop(make: ->(tier) { tier == 19 }, **parts))

    assert_raised(/in \S+::Early, part 3 of \S+::Go, after \S+::Make ran/, found.first)
    assert_equal [:unconfirmed], twin.map(&:kind)
  end

  # Early raises first for an account that Open made, and not for one of OpenLate, so only a run that starts with that one
  # gets to the operation. The looking goes on for as many runs as the search may explore states: with 3, it ends just before
  # that run, and the first one is kept.
  def test_the_limit_on_the_runs_tried_drops_nothing
    raises = ->(tier) { tier == 19 }
    mod = shop(early: ->(tier, account) { tier == 19 && account.n == 0 }, make: raises, late: true)
    few, many = [3, 4].map do |states|
      level, found = check(mod, bounds: SEARCH.with(states:))
      assert_equal [:runtime, 1], [level.level, found.size]
      found.first
    end

    assert_raised(/in \S+::Early, part 1 of \S+::Go, before \S+::Make ran/, few)
    assert_match(/\A\S+::Make raised/, many.message)
    assert_equal %w[OpenLate Go], called(many)
  end

  # The good run is the 2nd after the first one found.
  def test_the_limit_on_looking_further_drops_nothing
    mod = shop(early: ->(tier, account) { tier == 19 && account.n == 0 }, make: ->(tier) { tier == 19 }, late: true)
    { 0 => "Early", 1 => "Early", 2 => "Make" }.each do |further, raiser|
      level, found = looking_further(further) { check(mod, bounds: SEARCH) }

      assert_equal [:runtime, 1], [level.level, found.size]
      raiser == "Make" ? assert_match(/\A\S+::Make raised/, found.first.message) : assert_raised(/in \S+::Early, part 1 of \S+::Go, before \S+::Make ran/, found.first)
    end
  end

  # Said only when a run was left untried: 14 runs follow the first one found, so a limit of 14 leaves none.
  def test_the_finding_says_when_the_limit_left_a_run_untried
    raises = ->(tier) { tier == 19 }
    mod = shop(early: raises, make: raises)
    said = [0, 13, 14, 1_000].map do |further|
      found = nil
      looking_further(further) { _, found = check(mod) }
      message = found.first.message
      assert_equal [:counterexample, "It was raised in"], [found.first.kind, message.lines[1][0, 16]]
      message.lines[2..].map(&:chomp)
    end
    next_step = "Next: correct the code, or refuse this call with a guard."
    untried = ->(limit) { "Not every run was tried: Pinky looks through #{limit} more at most, for one in which #{mod}::Make raises it itself." }

    assert_equal [[untried.call(0), next_step], [untried.call(13), next_step], [next_step], [next_step]], said
  end

  # Another limit may end the looking first, and a run in which the operation itself raises needs no such line.
  def test_a_run_of_the_operation_itself_says_nothing_of_the_limit
    mod = shop(early: ->(tier, account) { tier == 19 && account.n == 0 }, make: ->(tier) { tier == 19 }, late: true)
    [1, 2].each do |further|
      _, found = looking_further(further) { check(mod) }
      assert_equal further == 1, found.first.message.include?("Not every run was tried"), further
    end
  end

  # Each of the operation's paths raises at a tier of its own, and its first run is the 2nd that is tried. The runs after
  # that one are counted for all of the paths together, and each path still has its first run.
  def test_the_paths_of_a_step_share_the_limit
    played = [1, 4].map do |paths|
      tiers = (19...(19 + paths)).to_a
      mod = shop(early: ->(tier) { tiers.any? { |one| tier == one } }, make: ->(tier) { tiers.any? { |one| tier == one } })
      _, found = nil
      runs = counting_runs { looking_further(5) { _, found = check(mod) } }
      assert_match(/It was raised in \S+::Early/, found.first.message)
      runs
    end

    assert_equal [2 + 5, (4 * 2) + 5], played
  end

  # What `pnk check`'s search finds says it too (#341). It tries 0 and 1.
  def searched(mod) = Pinky::Internal::Search.run(mod, bounds: SEARCH).findings

  def test_an_error_that_the_search_meets_in_a_flow_names_the_part
    raises = ->(tier) { tier == 1 }
    {
      { early: raises } => "in %<mod>s::Early, part 1 of %<mod>s::Go",
      { make: raises } => "in %<mod>s::Make, part 2 of %<mod>s::Go",
      { rule: raises } => "as %<mod>s::Go checked its own rules, after all its parts ran"
    }.each do |how, where|
      mod = shop(**how)
      found = searched(mod)

      assert_equal [[:error, mod::Go]], found.map { |one| [one.kind, one.run.steps.last.operation] }
      assert_equal "#{mod}::Go raised ArgumentError: retired tier.\nIt was raised #{format(where, mod:)}.\n" \
                   "Next: correct the code, or refuse this call with a guard.", found.first.message
    end
    assert_empty searched(shop)
  end

  # An app's own Pinky::Violation may have a next step, which stays the last line.
  def test_a_next_step_that_the_app_wrote_stays_last
    raises = ->(tier) { tier == 1 && raise(Pinky::Violation, "retired tier\nNext: use another.") }
    mod = shop(early: raises)

    assert_equal ["retired tier\nIt was raised in #{mod}::Early, part 1 of #{mod}::Go.\nNext: use another."], searched(mod).map(&:message)
  end

  # What the app can raise, and what a finding says for it.
  TEXTS = {
    "bad tag \xff" => "bad tag \uFFFD", "\u00e9 \xff" => "\u00e9 \uFFFD", "\xff".b => "\uFFFD", "\u00e9".b => "\u00e9", "" => "",
    "\u00e9".encode("UTF-16LE") => "\u00e9", "\u00e9".encode("ISO-8859-1") => "\u00e9", "odd".dup.force_encoding("UTF-7") => "odd"
  }.freeze

  # Ruby raises when it splits a message that isn't text, or puts two encodings together. The finding was lost to that (#341).
  def test_a_message_in_any_bytes_is_still_a_finding
    TEXTS.each do |bytes, text|
      { ArgumentError => "ArgumentError: #{text}", Pinky::Violation => text }.each do |error, said|
        [[1, ->(mod) { searched(mod) }, :error], [19, ->(mod) { check(mod).last }, :counterexample]].each do |at, look, kind|
          raises = ->(tier) { tier == at && raise(error, bytes.dup) }
          { { early: raises, make: raises } => "\nIt was raised in ", { make: raises, parts: %i[Make] } => "" }.each do |how, line|
            mod = shop(**how)
            found = look.call(mod)
            what = [bytes, error, kind, how.keys].inspect

            assert_equal [kind], found.map(&:kind), what
            message = found.first.message
            assert_equal [Encoding::UTF_8, true], [message.encoding, message.valid_encoding?], what
            assert_includes message, said, what
            assert_includes message, line, what
          end
        end
      end
    end
  end

  # Whoever adds a line to a message needn't know where it comes from.
  def test_a_line_is_added_to_a_message_in_any_bytes
    TEXTS.each do |bytes, text|
      assert_equal "#{text}\none more", Pinky::Internal::Run.with_line(bytes, "one more"), bytes.inspect
    end
    assert_equal "\uFFFD\none more\nNext: do this.", Pinky::Internal::Run.with_line("\xff\nNext: do this.", "one more")
  end

  # An app's error whose own message raises, through `message` or through `to_s`, and its twin, whose message gives text.
  BROKEN = { message: "in message", to_s: "in to_s" }.freeze

  def broken(base, way) = Class.new(base) { define_method(way) { raise "in #{way}" } }
  def working(base) = Class.new(base) { define_method(:message) { "no shelf" } }

  # What the block gives. An error whose message raises would stop the test run too, so it fails with its class alone.
  def escaped(what)
    yield
  rescue Exception => e
    flunk "#{what}: the check stopped with #{e.class}"
  end

  # Such a message stopped the check, with no finding (#387). Now the finding names the call and the error's class, and
  # says what its message raised. For the search and for the proof, in a flow and in an operation.
  def test_an_error_whose_message_raises_is_still_a_finding
    [StandardError, Pinky::Violation].product(BROKEN.keys).each do |base, way|
      [[1, ->(mod) { searched(mod) }, :error], [19, ->(mod) { check(mod).last }, :counterexample]].each do |at, look, kind|
        { broken(base, way) => ", whose message raised RuntimeError: #{BROKEN.fetch(way)}.\n", working(base) => "no shelf" }.each do |error, said|
          raises = ->(tier) { tier == at && raise(error) }
          { { early: raises, make: raises } => "Go", { make: raises, alone: true } => "Make" }.each do |how, called|
            mod = shop(**how)
            what = [base, way, kind, said, called].inspect
            found = escaped(what) { look.call(mod) }

            assert_equal [kind], found.map(&:kind), what
            assert_includes found.first.message, said, what
            next unless said.start_with?(",")

            assert found.first.message.start_with?("#{mod}::#{called} raised #{error}, whose message raised "), what
            assert_includes found.first.message, "\nIt was raised in #{mod}::Early, part 1 of #{mod}::Go", what if called == "Go"
          end
        end
      end
    end
  end

  # A message that raises an error whose own message raises in turn says only the class of that one.
  def test_a_message_that_raises_an_unreadable_error_names_its_class
    inner = broken(StandardError, :message)
    outer = Class.new(StandardError) { define_method(:message) { raise inner } }
    found = escaped("nested") { searched(shop(make: ->(tier) { tier == 1 && raise(outer) }, alone: true)) }

    assert_equal ["#{outer}, whose message raised #{inner}."], found.map { |one| one.message.lines.first.split(" raised ", 2).last.chomp }
  end

  # The proof compares where two errors were raised, and an app's error may answer that itself, and raise.
  def test_an_error_whose_lines_raise_is_still_a_finding_of_the_proof
    [broken(StandardError, :backtrace_locations), StandardError].each do |error|
      raises = ->(tier) { tier == 19 && raise(error, "retired tier") }
      _, found = check(shop(early: raises, make: raises))

      assert_equal [:counterexample], found.map(&:kind), error.inspect
      assert_match(/\A\S+::Go raised #{Regexp.escape(error.to_s)}: retired tier\.\nIt was raised in /, found.first.message)
    end
  end

  # The same for an operation that is called on its own.
  def test_a_message_in_any_bytes_is_a_finding_of_an_operation_too
    TEXTS.each do |bytes, text|
      [ArgumentError, Pinky::Violation].each do |error|
        [[1, ->(mod) { searched(mod) }, :error], [19, ->(mod) { check(mod).last }, :counterexample]].each do |at, look, kind|
          found = look.call(shop(make: ->(tier) { tier == at && raise(error, bytes.dup) }, alone: true))

          assert_equal [[kind, "Make"]], found.map { |one| [one.kind, (one.run&.steps&.last&.operation || "::Make").to_s.split("::").last] }, bytes.inspect
          assert_equal [true, true], [found.first.message.valid_encoding?, found.first.message.include?(text)], bytes.inspect
        end
      end
    end
  end

  # Sell adds an item of another module, then makes a receipt. A flow reads each aggregate for its rules, also when it has
  # none, and the item raises when it is read at `bad`. The receipt raises the same at 19, but only for an n that no account has.
  def across(bad:, rule: false)
    raises = ->(tier) { raise(ArgumentError, "retired tier") if tier == bad }
    stock = Module.new do
      extend Pinky::BoundedContext
      exposes :show
      exposes :add, to: :flows
      added = const_set(:Added, Class.new(Pinky::Event) { field :tier, Integer })
      item = const_set(:Item, Class.new(Pinky::Aggregate) {
        field :tier, Integer
        evolve { creates(added) { |event| new(tier: event.tier) } }
        define_method(:price) { raises.call(tier) || 1 }
      })
      const_set(:Add, Class.new(Pinky::Operation) {
        creates item
        emits added
        input { field :tier, Integer, min: 0, max: 100 }
        define_method(:decide) { |input| [added.new(tier: input.tier)] }
      })
      const_set(:Show, Class.new(Pinky::Operation) { reads item; answers :price })
    end
    self.class.const_set("Stock#{stock.object_id}", stock)
    mod = Module.new do
      extend Pinky::BoundedContext
      exposes :open, :sell
      opened = const_set(:Opened, Class.new(Pinky::Event) { field :n, Integer })
      made = const_set(:Made, Class.new(Pinky::Event) { field :tier, Integer })
      account = const_set(:Account, Class.new(Pinky::Aggregate) { field :n, Integer; evolve { creates(opened) { |event| new(n: event.n) } } })
      receipt = const_set(:Receipt, Class.new(Pinky::Aggregate) {
        field :tier, Integer
        invariant("a small tier") { |one| one.tier <= 1000 }
        evolve { creates(made) { |event| new(tier: event.tier) } }
      })
      const_set(:Open, Class.new(Pinky::Operation) { creates account; emits opened; define_method(:decide) { |_| [opened.new(n: 0)] } })
      zero = const_set(:Zero, Class.new(Pinky::Operation) { reads account; answers :n })
      make = const_set(:Make, Class.new(Pinky::Operation) {
        creates receipt
        emits made
        input { field :tier, Integer, min: 0, max: 100; field :n, Integer }
        define_method(:decide) { |input| input.tier == 19 && input.n == 7 ? raise(ArgumentError, "retired tier") : [made.new(tier: input.tier)] }
      })
      const_set(:Sell, Class.new(Pinky::Flow) {
        part stock.const_get(:Add)
        part zero
        part make
        ensures("the item has a price") { |_, after, _| after.item.price > 0 } if rule
      })
    end
    self.class.const_set("Shop#{mod.object_id}", mod)
  end

  READING = { false => "read what its parts did, after all of them ran", true => "checked its own rules, after all its parts ran" }.freeze

  def test_a_flow_without_rules_isnt_told_that_it_checked_them
    READING.each do |rule, words|
      mod = across(bad: 1, rule:)
      message = searched(mod).find { |one| one.run.steps.last.operation == mod::Sell }.message

      assert_equal "It was raised as #{mod}::Sell #{words}.", message.lines[1].chomp
      assert_empty searched(across(bad: 50, rule:)), rule
    end
  end

  # The same words where the proof finds it.
  def test_the_proof_doesnt_say_it_either
    READING.each do |rule, words|
      mod = across(bad: 19, rule:)
      _, found = check(mod)

      assert_equal [:counterexample], found.map(&:kind)
      assert_match(/\AIt was raised as #{mod}::Sell #{words}\. #{mod}::Make raises the same error when it creates with /, found.first.message.lines[1])
    end
  end

  def looking_further(runs)
    usual = INDUCTION.send(:remove_const, :FURTHER)
    INDUCTION.const_set(:FURTHER, runs)
    yield
  ensure
    INDUCTION.send(:remove_const, :FURTHER)
    INDUCTION.const_set(:FURTHER, usual)
  end

  # How many runs of a flow the proof plays in the block.
  def counting_runs
    runs = 0
    usual = INDUCTION.instance_method(:play_flow)
    INDUCTION.define_method(:play_flow) { |*given| usual.bind_call(self, *given).tap { runs += 1 } }
    yield
    runs
  ensure
    INDUCTION.define_method(:play_flow, usual)
    INDUCTION.send(:private, :play_flow)
  end
end
