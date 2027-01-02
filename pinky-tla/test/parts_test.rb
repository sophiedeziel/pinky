# frozen_string_literal: true

require "minitest/autorun"
require "pinky/internal/tla/conformance/parts"
require_relative "support/exported"

# The parts of the flows of the app below, against support/specs/parts/Crossings.tla, its own export. Each case puts one definition in the
# place of the right one. The spec is recorded, so no test starts Java. After a change to it: RECORD=1.
class PartsTest < Minitest::Test
  include Exported

  SPECS = File.join(__dir__, "support/specs/parts")
  RECORDED = "#{SPECS}/Crossings.xml.gz"
  APP = <<~RUBY
    module Passes
      extend Pinky::BoundedContext
      exposes :issue
      exposes :use_rides, :see_pass, to: :flows
      class Issued < Pinky::Event; field :rides, Integer; end
      class Used < Pinky::Event; field :rides, Integer; end
      class Pass < Pinky::Aggregate
        field :rides, Integer, min: 0
        evolve do
          creates(Issued) { |event| new(rides: event.rides) }
          on(Used) { |pass, event| pass.with(rides: pass.rides - event.rides) }
        end
      end
      class Issue < Pinky::Operation
        creates Pass
        emits Issued
        input { field :rides, Integer, min: 1, max: 10 }
        def decide(input) = [Issued.new(rides: input.rides)]
      end
      class UseRides < Pinky::Operation
        changes Pass
        emits Used
        input { field :rides, Integer, min: 1, max: 20 }
        requires("it has the rides", refusal: :too_few) { |pass, input| pass.rides >= input.rides }
        def decide(_pass, input) = [Used.new(rides: input.rides)]
      end
      class SeePass < Pinky::Operation
        reads Pass
        answers :rides
      end
    end
    module Crossings
      extend Pinky::BoundedContext
      exposes :schedule, :board_with_pass, :fill, :board_twice
      class Scheduled < Pinky::Event; field :capacity, Integer; end
      class Boarded < Pinky::Event; field :passengers, Integer; end
      class Sailing < Pinky::Aggregate
        field :capacity, Integer, min: 1, max: 500
        field :aboard, Integer, min: 0
        evolve do
          creates(Scheduled) { |event| new(capacity: event.capacity, aboard: 0) }
          on(Boarded) { |sailing, event| sailing.with(aboard: sailing.aboard + event.passengers) }
        end
      end
      class Schedule < Pinky::Operation
        creates Sailing
        emits Scheduled
        input { field :capacity, Integer, min: 1, max: 500 }
        def decide(input) = [Scheduled.new(capacity: input.capacity)]
      end
      class Board < Pinky::Operation
        changes Sailing
        emits Boarded
        input { field :passengers, Integer, min: 1, max: 20 }
        requires("there is room", refusal: :full) { |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }
        def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]
      end
      class BoardWithPass < Pinky::Flow
        part Passes::UseRides, rides: :passengers
        part Board
      end
      class BoardTwice < Pinky::Flow
        part Board, passengers: :first
        part Board, passengers: :second
      end
      class Fill < Pinky::Flow
        part Passes::SeePass, rides: :passengers
        part Board
      end
    end
  RUBY

  def self.recorded = @recorded ||= RecordedJava.spec("#{SPECS}/Crossings.tla", RECORDED, ["#{SPECS}/Crossings.tla", "#{LIBRARY}/Pinky.tla"], library: LIBRARY)

  # The right spec with these cases, and without the definitions in `without`.
  def spec(*cases, without: [])
    all = PartsTest.recorded.root.definitions
    right = all.take_while { |one| one.name != "Cases" }.reject { |one| without.include?(one.name) }
    planted = cases.to_h { |name| [name[/\A.+(?=__)/], all.find { |one| one.name == name } || flunk("no #{name}")] }.to_h { |name, one| [name, one.with(name:)] }
    definitions = right.map { |one| planted.delete(one.name) || one } + planted.values
    definitions = definitions.map { |one| one.with(body: named(one.body)) }
    PartsTest.recorded.with(modules: { "Crossings" => PartsTest.recorded.root.with(definitions:) })
  end

  # A case calls another one by the name that it takes the place of.
  def named(expression)
    value = expression.form == :call ? expression.value.sub(/__[a-z_]+\z/, "") : expression.value
    expression.with(value:, parts: expression.parts.map { |part| named(part) }, definitions: expression.definitions.map { |one| one.with(body: named(one.body)) })
  end

  def compare(*, changes: {}, search: false, **)
    modules = app(APP, changes)
    tries = tries(modules, search) if search
    Pinky::Internal::Prover::Solver.open { |solver| TLA::Conformance::Parts.of(spec(*, **), modules, folder: SPECS, solver:, tries:) }.to_h { |row| [row.name, row] }
  end

  # `search` is true, or the bounds of the search.
  def tries(modules, search)
    reached = Pinky::Internal::Proof::Reached.new
    bounds = Pinky::Internal::Search::BOUNDS.with(steps: 3, per_kind: 1, **(search == true ? {} : search))
    TLA::Conformance::Tries.new(reached, Pinky::Internal::Search.run(*modules, bounds:) { |system, steps| reached.add(system, steps) })
  end

  PARTS = %w[Board Passes_UseRides Passes_SeePass].freeze
  # What a flow's row says when each part is done and gets what the code gives it.
  def searched(*parts) = ["each part gets what the code gives it", *parts.map { |one| "its part #{one} is done" }, "a flow reads searched, as RFC 0016 says, also when each part is done"]

  # Only this part is open, for this reason, and the flows that use it say so.
  def assert_open(name, words, *cases, status: :open, **)
    found = compare(*cases, **)
    assert_equal [status, []], [found.fetch(name).status, found.fetch(name).notes], cases.inspect
    assert found.fetch(name).reasons.any? { |reason| reason.match?(words) }, found.fetch(name).reasons.inspect
    (PARTS - [name]).each { |other| assert_equal :done, found.fetch(other).status, other }
    found
  end

  def test_each_part_that_does_what_its_operation_does_is_done
    found = compare

    assert_equal PARTS.to_h { |name| [name, [:done, [], []]] }, found.slice(*PARTS).transform_values { |row| [row.status, row.reasons, row.notes] }
    assert_equal PARTS + %w[BoardTwice BoardWithPass Fill], found.keys
  end

  # The prover can't follow this decide, so real calls are compared, from what the search of the app reached.
  def test_a_part_that_can_not_be_followed_is_searched
    hidden = ->(more) { { "[Boarded.new(passengers: input.passengers)]" => "[Boarded.new(passengers: input.passengers.digits.reverse.reduce(0) { |all, one| all * 10 + one }#{more})]" } }
    assert_equal :open, compare(changes: hidden.call("")).fetch("Board").status

    found = compare(changes: hidden.call(""), search: true)
    assert_equal [:searched, [], :done], [found.fetch("Board").status, found.fetch("Board").reasons, found.fetch("Passes_UseRides").status]
    assert_match(/calls tried, and [\d,]+ of them got through and were compared, from the states of a search/, found.fetch("Board").searched.words)
    assert_equal [:searched, []], [found.fetch("BoardWithPass").status, found.fetch("BoardWithPass").reasons]
    assert_includes found.fetch("BoardWithPass").notes, "its part Board is searched"

    wrong = compare(changes: hidden.call(" + 1"), search: true).fetch("Board")
    assert_equal [:open, "Crossings::Board"], [wrong.status, wrong.run.steps.last.operation.to_s]
  end

  # The prover can't follow Board here, so each flow that has it is played whole too, by real calls (#182, PR 2): from what the search reached,
  # and from states made from the rules. `more` is added to what Board stores, and depends on the state.
  def hidden(more = "") = { "def decide(_sailing, input) = [Boarded.new(passengers: input.passengers)]" => "def decide(sailing, input) = [Boarded.new(passengers: input.passengers.digits.reverse.reduce(0) { |all, one| all * 10 + one }#{more})]" }

  def test_a_flow_with_a_part_that_is_not_proved_is_compared_by_real_calls
    found = compare(changes: hidden, search: { steps: 1 })

    assert_equal [:searched, []], [found.fetch("Board").status, found.fetch("Board").reasons]
    %w[BoardTwice BoardWithPass Fill].each do |name|
      row = found.fetch(name)
      assert_equal [:searched, [], nil], [row.status, row.reasons, row.run], name
      assert_match(/\Aa part isn't proved, so the whole flow was compared by real calls: [\d,]+ of [\d,]+ calls tried, and [\d,]+ of them got through and were compared, from \d+ states that a search reached and 36 made from the rules: searched up to 1 step/, row.notes.last)
      # Every pairing of 12 sailings and 3 passes.
      assert_equal 36, row.searched.made
      # A call that the flow refuses is tried, and not compared (#421).
      assert_operator row.searched.compared, :<, row.searched.tried, name
      assert_operator row.searched.compared, :>, 0, name
    end
    # Where each part is done, no flow is played.
    assert_nil compare(search: { steps: 1 }).fetch("BoardTwice").searched
  end

  # Board, compared alone, starts only from the states that the search reached, where nobody is aboard. In BoardTwice, its second call
  # starts from what the first one left, which a run of the search reaches.
  def test_a_part_that_breaks_only_after_an_earlier_part_is_found_with_its_run
    found = compare(changes: hidden(" + (sailing.aboard > 0 ? 1 : 0)"), search: { steps: 1 })

    assert_equal :searched, found.fetch("Board").status
    row = found.fetch("BoardTwice")
    assert_equal :open, row.status
    assert_equal "the state after isn't the spec's (line #{row.line})", row.reasons.first
    assert_includes row.reasons, "its part Board is searched"
    assert_equal ["Crossings::Schedule", "Crossings::BoardTwice"], row.run.steps.map { |step| step.operation.to_s }
  end

  # The same for a refusal: the second Board refuses a small sailing that has someone aboard, where the spec lets it board.
  def test_a_refusal_only_after_an_earlier_part_is_found
    stricter = { "{ |sailing, input| sailing.capacity - sailing.aboard >= input.passengers }" => "{ |sailing, input| (sailing.aboard.digits.sum.zero? || sailing.capacity > 400) && sailing.capacity - sailing.aboard >= input.passengers }" }
    found = compare(changes: hidden.merge(stricter), search: { steps: 1 })

    assert_equal :searched, found.fetch("Board").status
    row = found.fetch("BoardTwice")
    assert_equal [:open, "the code refuses with :full, and the spec allows it"], [row.status, row.reasons.first]
    assert_equal ["Crossings::Schedule", "Crossings::BoardTwice"], row.run.steps.map { |step| step.operation.to_s }
  end

  # BoardWithPass boards once, so only a state made from the rules, with someone aboard already, shows it. No run of the search leads there.
  def test_a_part_that_breaks_only_from_a_state_made_from_the_rules_names_that_state
    row = compare(changes: hidden(" + (sailing.aboard > 0 ? 1 : 0)"), search: { steps: 1 }).fetch("BoardWithPass")

    assert_equal [:open, nil], [row.status, row.run]
    assert_match(/\Athe state after isn't the spec's \(line \d+\), from a state made from the rules that no run of the search reaches: Sailing capacity \d+, aboard [12]; Pass rides \d+, with /, row.reasons.first)
  end

  # The states made from the rules are limited by the rules of the code alone. The spec isn't asked, so none of its requirements, design
  # only or not, can limit them (RFC 0016).
  def test_states_made_from_the_rules_keep_only_the_rules_of_the_code
    made = lambda do |changes|
      modules = app(APP, changes)
      kinds = %w[Crossings::Sailing Passes::Pass].map { |name| TLA::Connection.aggregates(modules).find { |one| one.name == name } }
      tries(modules, { steps: 1 }).starts_of(kinds).reject(&:steps).map { |start| start.system.values.first.then { |sailing| [sailing.capacity, sailing.aboard] } }.uniq
    end
    free = made.call({})
    kept = made.call({ "    field :aboard, Integer, min: 0\n" => "    field :aboard, Integer, min: 0\n    invariant(\"nobody stands\", refusal: :full) { |sailing| sailing.aboard <= sailing.capacity }\n" })

    assert_equal 12, free.size
    # Every pairing of the records of two kinds, each once.
    modules = app(APP)
    kinds = %w[Crossings::Sailing Passes::Pass].map { |name| TLA::Connection.aggregates(modules).find { |one| one.name == name } }
    assert_equal [36, 36], tries(modules, { steps: 1 }).starts_of(kinds).reject(&:steps).map(&:system).then { |all| [all.size, all.uniq.size] }
    assert_includes free, [1, 2]
    assert_equal free.reject { |capacity, aboard| aboard > capacity }, kept
  end

  # #459: the states made from the rules have a share of the calls of their own. Chosen over all starts together, the many calls from the
  # states that the search reached would leave them few.
  def test_states_made_from_the_rules_have_a_share_of_their_own
    modules = app(APP)
    reached = Pinky::Internal::Proof::Reached.new
    search = Pinky::Internal::Search.run(*modules, bounds: Pinky::Internal::Search::BOUNDS.with(steps: 1, per_kind: 1)) { |system, steps| reached.add(system, steps) }
    kinds = %w[Crossings::Sailing Passes::Pass].map { |name| TLA::Connection.aggregates(modules).find { |one| one.name == name } }
    flow = Object.const_get(:Crossings).__send__(:_operation, :board_twice)
    made = []
    bound = TLA::Conformance::Tries.new(reached, search, most: 5).each_call(flow, kinds) { |played| made << played.run.nil? }

    assert_equal [5, 5], [made.count(false), made.count(true)]
    assert_equal 10, bound.tried
    assert_operator bound.calls, :>, 10
  end

  # The page's row for a flow whose limits differ from the spec's by one: the real calls try one value past each limit. Its twin is
  # BoardWithPass itself, searched above.
  def test_a_flow_whose_limit_differs_by_one_is_found_by_a_real_call
    row = compare("BoardWithPass__limit", changes: hidden, search: { steps: 1 }).fetch("BoardWithPass")

    assert_equal :open, row.status
    assert_equal "the code refuses with :invalid_input, and the spec refuses with :not_found", row.reasons.first
    assert_equal 21, row.run.steps.last.values.fetch(:passengers)
  end

  # tickoff's question on #435: a spec without a part's _keeps leaves what the part stores open. That part has a value that the export
  # couldn't follow, so it is open, and so is every flow that has it: no flow reads searched, nor is played by real calls.
  def test_a_part_that_leaves_a_value_open_keeps_its_flows_open
    [false, { steps: 1 }].each do |search|
      found = compare("Board_after__any", "Fill__any", "BoardWithPass__any", "BoardTwice__any", search:)
      %w[BoardTwice BoardWithPass Fill].each do |name|
        row = found.fetch(name)
        assert_equal [:open, nil], [row.status, row.searched], name
        assert_includes row.reasons, "its part Board is open"
      end
    end
  end

  # RFC 0016, "Flows": a flow has no code between its parts. When each part is done and gets what the code gives it, the flow reads
  # searched, never done, and names each part.
  def test_a_flow_whose_parts_get_what_the_code_gives_them_is_searched
    found = compare

    assert_equal [:searched, [], searched("Passes_UseRides", "Board")], found.fetch("BoardWithPass").then { |row| [row.status, row.reasons, row.notes] }
    assert_equal [:searched, [], searched("Passes_SeePass", "Board")], found.fetch("Fill").then { |row| [row.status, row.reasons, row.notes] }
    assert_equal [:searched, [], searched("Board")], found.fetch("BoardTwice").then { |row| [row.status, row.reasons, row.notes] }
    # Without its LETs, it says the same.
    assert_equal [:searched, []], compare("BoardTwice__nested").fetch("BoardTwice").then { |row| [row.status, row.reasons] }
    # It never reads better than its worst part.
    assert_equal [:open, ["each part gets what the code gives it", "its part Passes_SeePass is done", "its part Board is open"]], compare("Board_after__effect").fetch("Fill").then { |row| [row.status, row.reasons] }
    # A part that only the spec has: its own row isn't built, and the flow is open.
    found = compare("Ghost_allowed__new", "Fill__ghost")
    assert_equal [:not_built, :open], [found.fetch("Ghost").status, found.fetch("Fill").status]
    assert_includes found.fetch("Fill").reasons, "the code runs Passes_SeePass, Board, and the spec asks Passes_SeePass, Ghost, Board"
  end

  # The regression tests of #182: each flow below has parts that are all done, and one of them is given something else than in the code.
  def test_a_part_given_something_else_than_in_the_code_is_open
    given = lambda do |name, *cases|
      row = compare(*cases).fetch(name)
      assert_equal :open, row.status, cases.inspect
      row.reasons.reject { |one| one.start_with?("its part ") }.tap { |all| refute_includes all, "each part gets what the code gives it" }.map { |one| one.sub(/\(Crossings\.tla:\d+\)/, "(line)") }
    end
    leaves = "and the code gives it the sailing that Board leaves"
    # #181's trial, and a flow that changes two records at once: the second part starts from the state before the first.
    assert_equal ["Board_allowed gets sailing for its state (line), #{leaves}"], given.call("BoardTwice", "BoardTwice__stale")
    assert_equal ["Board_after gets sailing for its state (line), #{leaves}"], given.call("BoardTwice", "BoardTwice__stale_after")
    # storefront's price and tax rate swapped, and the rate replaced by 0.
    swapped = given.call("BoardTwice", "BoardTwice__swapped")
    assert_includes swapped, "Board_allowed gets the flow's input second for passengers (line), and the code gives it the flow's input first"
    assert_includes swapped, "Board_allowed gets the flow's input first for passengers (line), and the code gives it the flow's input second"
    assert_equal ["Board_after gets 0 for passengers (line), and the code gives it the flow's input first"], given.call("BoardTwice", "BoardTwice__zero")
    # storefront's Return that refunds the quantity as cents: another input of the same type.
    assert_equal ["Board_allowed gets the flow's input first for passengers (line), and the code gives it the flow's input second"], given.call("BoardTwice", "BoardTwice__other_input")
    # storefront's Pay where the caller names the order: what the spec leaves open is what an earlier part answers in the code.
    assert_equal ["Board_allowed gets any value for passengers (line), and the code gives it what Passes_SeePass answers as rides",
                  "Board_after gets any value for passengers (line), and the code gives it what Passes_SeePass answers as rides"], given.call("Fill", "Fill__caller")
  end

  # printfarm's question on #459: a part of a flow of this module can write a record of a kind that the spec has no variable for. The
  # export leaves it out, and nothing compares what it does, so the flow says so and stays open. Its twin, without that part, is searched
  # above.
  def test_a_flow_that_writes_a_record_the_spec_does_not_have_says_so
    logs = "module Logs\n  extend Pinky::BoundedContext\n  exposes :note, to: :flows\n  class Noted < Pinky::Event; end\n  class Entry < Pinky::Aggregate\n    evolve { creates(Noted) { |_event| new } }\n  end\n" \
           "  class Note < Pinky::Operation\n    creates Entry\n    emits Noted\n    def decide(_input) = [Noted.new]\n  end\nend\nmodule Crossings\n"
    row = compare(changes: { "module Crossings\n" => logs, "  part Board\n  end\n  class BoardTwice" => "  part Board\n    part Logs::Note\n  end\n  class BoardTwice" }).fetch("BoardWithPass")

    assert_equal :open, row.status
    assert_includes row.reasons, "Logs::Note writes a record that this spec has no variable for, so it stays open: what it writes, answers or refuses isn't compared"
  end

  # From the comments on #181: each flow has the same parts as in the code, and each part is done, so only what the flow does with them
  # shows the mistake. Their twin is BoardTwice, and BoardWithPass, searched above.
  def test_a_flow_that_undoes_or_skips_a_part_or_gives_it_one_id_is_open
    reasons = lambda do |name, one|
      row = compare(one).fetch(name)
      assert_equal :open, row.status, one
      row.reasons.map { |reason| reason.sub(/\(Crossings\.tla:\d+\)/, "(line)") }
    end
    unread = "Pinky can't read the new value of sailing (line): write it as the export does, with a LET for each state and answer"
    # tickoff's, on #327: the second boarding is undone.
    assert_equal [unread, "its part Board is done"], reasons.call("BoardTwice", "BoardTwice__undone_if")
    assert_equal [unread, "its part Board is done"], reasons.call("BoardTwice", "BoardTwice__undone_except")
    # #297: a way to go that skips the ride, which the code always uses.
    assert_equal ["the spec doesn't say what passes_pass becomes, and the code changes it", "its part Passes_UseRides is done", "its part Board is done"],
                 reasons.call("BoardWithPass", "BoardWithPass__skip")
    # storefront's Fulfil, on #297: a fixed id for a part of this module.
    assert_equal ["Board_allowed gets 7 for its id sailing_id (line), and the code gives it the flow's input sailing_id",
                  "Board_after gets 7 for its id sailing_id (line), and the code gives it the flow's input sailing_id", "its part Board is done"],
                 reasons.call("BoardTwice", "BoardTwice__fixed_id")
  end

  # storefront's list from #297: a flow without a part, with its parts in another order, or that takes fewer ids than a caller can give.
  def test_a_flow_with_other_parts_is_open
    assert_equal ["the code runs Board, Board, and the spec asks Board"], compare("BoardTwice__missing").fetch("BoardTwice").reasons.first(1)
    assert_equal ["the code runs Passes_UseRides, Board, and the spec asks Board, Passes_UseRides"], compare("BoardWithPass__order").fetch("BoardWithPass").reasons.first(1)
    %w[BoardTwice__missing BoardWithPass__order].each { |one| assert_equal :open, compare(one).fetch(one[/\A[^_]+/]).status }
    assert_no_answer(/BoardTwice takes sailing_id from/) { compare("Operations__narrow") }
  end

  # Decision 4a of #182: a flow written in another form than the export's is open, with the line, and the others are still compared.
  def test_a_flow_in_another_form_is_open_with_its_line
    found = compare("Fill__no_answer", without: %w[Passes_SeePass_rides])

    assert_equal :open, found.fetch("Fill").status
    assert_includes found.fetch("Fill").reasons, "Pinky can't read what Board_allowed gets for passengers (Crossings.tla:#{found.fetch("Fill").line + 1}): write it as the export does, with a LET for each state and answer"
    assert_equal :searched, found.fetch("BoardWithPass").status
  end

  # #431's review: a part with no row of its own is named, and the flow stays open.
  def test_a_part_without_a_row_is_named
    modules = app(APP)
    spec = spec()
    asked = TLA::Connection.new(spec, modules).asked(SPECS)
    row = Pinky::Internal::Prover::Solver.open do |solver|
      parts = TLA::Conformance::Parts.new(spec, modules, asked, solver, nil)
      parts.__send__(:flow, asked.find { |one| one.name == "Fill" }, parts.__send__(:part, "Board").then { |board| { "Board" => board } })
    end

    assert_equal [:open, ["each part gets what the code gives it", "its part Passes_SeePass has no Passes_SeePass_allowed in the spec, so nothing was compared", "its part Board is done"]], [row.status, row.reasons]
  end

  def test_a_part_that_differs_is_open
    assert_open("Board", /\Athe code accepts, and the spec refuses with :full, /, "Board_allowed__guard")
    assert_open("Board", /\Athe state after isn't the spec's /, "Board_after__effect")
    assert_open("Passes_SeePass", /\Awhat it answers as rides isn't the spec's /, "Passes_SeePass_rides__answer")
    assert_open("Passes_SeePass", /\Athe state after isn't the spec's /, "Passes_SeePass_after__read")
  end

  # tickoff's, on #383: a part that reads the variable is right only when no earlier part has changed it, which nothing here shows.
  def test_a_part_that_reads_a_variable_by_its_name_is_open
    reads = ->(definition, name) { /\A#{definition} reads #{name} \(Crossings\.tla:\d+\), and a flow can start it from what an earlier part left: read before there/ }
    %w[stale stale_definition stale_let stale_domain].each { |one| assert_open("Board", reads.call("Board_allowed", "sailing"), "Board_allowed__#{one}", "Room_left__new") }
    # How the specs connect is checked first, and nothing in a part may say what happens to a variable.
    %w[Board_allowed__stale_primed Board_allowed__stale_unchanged Board_after__primed Passes_SeePass_rides__primed].each do |one|
      error = assert_raises(TLA::NoAnswer, one) { compare(one) }
      assert_match(/says what happens to a variable inside (a condition|the new value of another variable)/, error.message, one)
    end
    assert_open("Board", reads.call("Board_allowed", "passes_pass"), "Board_allowed__stale_other")
    %w[stale stale_value].each { |one| assert_open("Board", reads.call("Board_after", "sailing"), "Board_after__#{one}") }
    assert_open("Passes_SeePass", reads.call("Passes_SeePass_rides", "passes_pass"), "Passes_SeePass_rides__stale")
    assert_open("Passes_UseRides", reads.call("Passes_UseRides_allowed", "passes_pass"), "Passes_UseRides_allowed__stale")
    # Its twin gives `before` to another definition.
    assert_equal [:done, []], compare("Board_allowed__through", "Room_of__new").fetch("Board").then { |row| [row.status, row.reasons] }
  end

  # The export writes TRUE for a part without a condition. It refuses nothing, and it isn't a condition that lacks its label.
  def test_a_part_that_refuses_nothing_is_compared
    found = assert_open("Board", /\Athe code refuses with :full, and the spec allows it, /, "Board_allowed__nothing")

    assert found.fetch("Board").reasons.any? { |reason| reason.start_with?("the code refuses with :invalid_input, and the spec allows it") }
  end

  # An earlier part answers the passengers of Fill, so Board is asked for any number. The caller's are judged by the flow.
  def test_what_an_earlier_part_answers_can_be_any_value
    assert_open("Board", /\Athe code refuses with :invalid_input, and the spec allows it, .*input passengers 21\z/, "Board_allowed__limit")
  end

  # RFC 0016, "Flows": every copy is compared with the operation, so it can't drift.
  def test_a_copied_part_is_compared_with_the_other_modules_operation
    assert_open("Passes_UseRides", /\Athe code accepts, and the spec refuses with :too_few, /, "Passes_UseRides_allowed__copy")
    # The same mistake in the code and nowhere in the spec.
    assert_open("Passes_UseRides", /\Athe code refuses with :too_few, and the spec allows it, /, changes: { "pass.rides >= input.rides" => "pass.rides > input.rides" })
  end

  # Nothing is left out without a word.
  def test_a_part_that_is_not_whole_has_its_row
    assert_open("Ghost", /\Ano operation Ghost in the app\z/, "Ghost_allowed__new", status: :not_built)
    assert_open("Depart", /\Athe spec has Depart_after, and no Depart_allowed says when it is refused\z/, "Depart_after__new",
                changes: { "  class Board < Pinky::Operation" => "  class Depart < Pinky::Operation\n    changes Sailing\n    emits Boarded\n    def decide(_sailing, _input) = [Boarded.new(passengers: 1)]\n  end\n  class Board < Pinky::Operation" })
    assert_open("Board", /\Athe code changes a record, and the spec has no Board_after\z/, "Fill__inline", "BoardWithPass__inline", "BoardTwice__inline", without: %w[Board_after])
    assert_open("Passes_SeePass", /\Aa later part takes what it answers as rides, and the spec has no Passes_SeePass_rides\z/, "Fill__no_answer", without: %w[Passes_SeePass_rides])
  end

  # What the export couldn't follow is open. A condition without a label is no answer (RFC 0016).
  def test_what_is_not_written_is_open_and_never_done
    assert_open("Board", /\ABoard_after takes any_aboard, and Board_allowed doesn't, so nothing was compared\z/, "Board_after__any", "Fill__any", "BoardWithPass__any", "BoardTwice__any")
    assert_open("Board", /\Aa person still has to write what the export couldn't follow: app\/crossings\.rb:12 /, "Board_allowed__unwritten")
    assert_open("Passes_SeePass", /\Aa person still has to write what the export couldn't follow: app\/passes\.rb:9 /, "Passes_SeePass_rides__unwritten")
    error = assert_raises(TLA::NoAnswer) { compare("Board_allowed__unlabelled") }
    assert_match(/a condition without a label/, error.message)
  end
end
