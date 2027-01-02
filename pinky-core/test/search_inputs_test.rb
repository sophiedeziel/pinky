# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "pinky/internal/proof"

# RFC 0023: a call with more inputs than `inputs:` is tried in part.
class SearchInputsTest < Minitest::Test
  Search = Pinky::Internal::Search
  Inputs = Search::Inputs
  BOUNDS = Search::BOUNDS

  # The RFC's own example: only six zeros make the first guard refuse, and they aren't among the 10,000 chosen inputs. A
  # rule of the flow says the same, and no proof covers it. `guard` leaves the guard out.
  def self.cabins(guard: true)
    Module.new do
      booked = const_set(:Booked, Class.new(Pinky::Event) { field :people, Integer })
      booking = const_set(:Booking, Class.new(Pinky::Aggregate) {
        field :people, Integer
        invariant("a cabin holds four people", refusal: :full) { |b| b.people <= 4 }
        evolve { creates(booked) { |e| new(people: e.people) } }
      })
      people = ->(i) { i.a + i.b + i.c + i.d + i.e + i.f }
      book = const_set(:Book, Class.new(Pinky::Operation) {
        creates booking
        emits booked
        input { %i[a b c d e f].each { |name| field name, Integer, min: 0, max: 9 } }
        requires("someone travels", refusal: :nobody) { |i| people.(i).positive? } if guard
        requires("the cabin is large enough", refusal: :full) { |i| people.(i) <= 4 }
        define_method(:decide) { |i| [booked.new(people: people.(i))] }
      })
      const_set(:Reserve, Class.new(Pinky::Flow) {
        part book
        ensures("a cabin has someone in it", refusal: :nobody) { |_before, after, _input| after.booking.people.positive? }
      })
      extend Pinky::BoundedContext
      exposes :reserve
      exposes :book, to: :flows
    end
  end
  Cabins = cabins
  Unguarded = cabins(guard: false)

  def test_every_input_is_made_in_order_and_each_is_a_hash_of_its_own
    list = ->(given, ids) { Inputs.new(given, ids:, limit: 100, chosen: {}).to_a }

    assert_equal [{ a: 1, b: 3 }, { a: 1, b: 4 }, { a: 2, b: 3 }, { a: 2, b: 4 }], list.({ a: [1, 2], b: [3, 4] }, [{}])
    assert_equal [{ id: 7, a: 1 }, { id: 8, a: 1 }], list.({ a: [1] }, [{ id: 7 }, { id: 8 }])
    assert_equal [{}], list.({}, [{}])
    assert_equal [{ id: 7 }], list.({}, [{ id: 7 }])
    assert_empty list.({ a: [1], b: [] }, [{}])
    assert_empty list.({ a: [1] }, [])
    assert_equal 2, list.({ a: [1, 2] }, [{}]).map(&:object_id).uniq.size
  end

  # Ferries with a machine. `Rate` has 25 inputs on each ferry, and `Pair` two ids: of each ferry, and of one that
  # doesn't exist.
  module Fleet
    class Launched < Pinky::Event; end
    class Rated < Pinky::Event; end
    class Docked < Pinky::Event; end

    class Ferry < Pinky::Aggregate
      field :rated, Integer
      invariant("a ferry is rated once at most") { |ferry| ferry.rated <= 1 }
      machine :status, refusal: :wrong_status do
        on Launched, to: :sailing
        on Rated, from: :sailing
        on Docked, from: :sailing, to: :docked
      end
      evolve do
        creates(Launched) { new(rated: 0) }
        on(Rated) { |ferry, _| ferry.with(rated: 1) }
        on(Docked) { |ferry, _| ferry }
      end
    end

    class Launch < Pinky::Operation
      creates Ferry
      emits Launched
      def decide(_input) = [Launched.new]
    end

    class Rate < Pinky::Operation
      changes Ferry
      emits Rated
      input { %i[speed comfort].each { |name| field name, Integer, min: 0, max: 9 } }
      def decide(_ferry, _input) = [Rated.new]
    end

    # Only one of its 25 inputs is accepted.
    class Dock < Pinky::Operation
      changes Ferry
      emits Docked
      input { %i[pier berth].each { |name| field name, Integer, min: 0, max: 9 } }
      requires("the berth is free", refusal: :taken) { |_ferry, input| [input.pier, input.berth] == [2, 8] }
      def decide(_ferry, _input) = [Docked.new]
    end

    class Pair < Pinky::Operation
      reads Ferry
      answers :rated
      input do
        field :first, Pinky::Id
        field :second, Pinky::Id
      end
    end

    class Tour < Pinky::Flow
      part Rate
    end

    extend Pinky::BoundedContext
    exposes :launch, :rate, :dock, :pair, :tour
  end

  # chirp's (#289): a box takes two keys, and the search, with 2 steps, only calls the flow with one. So the flow has 100
  # inputs there, and 225 where only the proof calls it, to look for a run that breaks the rule. The one there is needs the
  # dials 0 and 2, and with inputs: 100 it is left out.
  module Desk
    class Cut < Pinky::Event
      field :teeth, Integer
    end

    class Opened < Pinky::Event
      field :low, Integer
      field :high, Integer
    end

    class Key < Pinky::Aggregate
      field :teeth, Integer
      evolve { creates(Cut) { |event| new(teeth: event.teeth) } }
    end

    class Box < Pinky::Aggregate
      field :low, Integer
      field :high, Integer
      invariant("keys 1 and 2 open no box", accept: :searched, because: "a trial") { |box| !(box.low == 1 && box.high == 2) }
      evolve { creates(Opened) { |event| new(low: event.low, high: event.high) } }
    end

    class CutKey < Pinky::Operation
      creates Key
      emits Cut
      input { field :teeth, Integer, min: 1, max: 2 }
      def decide(input) = [Cut.new(teeth: input.teeth)]
    end

    class ReadKey < Pinky::Operation
      reads Key
      answers :teeth
    end

    class TurnDials < Pinky::Operation
      reads Key
      answers :teeth
      input { %i[a b].each { |name| field name, Integer, min: 0, max: 9 } }
      requires("the dials are right", refusal: :wrong_dials) { |_key, input| [input.a, input.b] == [0, 2] }
    end

    class Open < Pinky::Operation
      creates Box
      emits Opened
      input { %i[low high].each { |name| field name, Integer } }
      def decide(input) = [Opened.new(low: input.low, high: input.high)]
    end

    class OpenBox < Pinky::Flow
      part TurnDials, teeth: :low
      part ReadKey, key_id: :second_key_id, teeth: :high
      part Open
      ensures("only the right dials open a box", refusal: :wrong_dials) { |_before, _after, input| [input.a, input.b] == [0, 2] }
    end

    extend Pinky::BoundedContext
    exposes :cut_key, :open_box
    exposes :read_key, :turn_dials, :open, to: :flows
  end

  def search(mod, **bounds) = Search.run(mod, bounds: BOUNDS.with(**bounds))
  def levels(mod, **bounds) = Pinky::Internal::Proof.run(mod, bounds: BOUNDS.with(**bounds)).levels

  # The calls that a search makes from each state, as [operation, how many].
  def made(mod, **bounds)
    calls = []
    watch = Pinky::Internal::Unwatched.dup
    watch.define_singleton_method(:called) { |called, count, _| calls << [called, count] }
    Search.run(mod, bounds: BOUNDS.with(**bounds), watch:)
    calls.reject { |_, count| count.zero? }
  end

  # The inputs tried of a call with fields of these sizes, as the search gives them.
  def tried(sizes, limit)
    given = sizes.each_with_index.to_h { |size, at| [:"f#{at}", (0...size).to_a] }
    Inputs.new(given, ids: [{}], limit:, chosen: {}).map(&:values)
  end

  def never(found, what) = found.vacuous.select { |one| one.what == what }.map(&:message)

  # The numbers that the RFC gives, on every Ruby. The digest is that of the 10,000 places the RFC was measured with.
  def test_the_places_are_those_of_the_rfc
    places = Inputs.places(250_000_000, 10_000)

    assert_equal 0xE220A8397B1DCDAF, Inputs.word(0)
    assert_equal [213_382_260, 62_826_837, 138_310_848], places.first(3)
    assert_equal "f9c6136bfd0b3d89", Pinky::Internal.then { require "digest"; Digest::SHA256.hexdigest(places.join(","))[0, 16] }
    assert_equal 10_000, places.uniq.size
  end

  def test_every_place_is_drawn_once_whatever_the_count
    [1, 2, 63, 64, 65, 300].each { |count| assert_equal (0...count).to_a, Inputs.places(count, count).sort }

    # More places than one 64-bit number can name.
    places = Inputs.places(5**40, 1_000)
    assert_equal 1_000, places.uniq.size
    assert places.all? { |place| place.between?(0, 5**40 - 1) }
    assert_operator places.max, :>, 2**64
  end

  def test_at_the_limit_every_input_is_tried_and_one_over_it_one_is_left_out
    all = (0...3).to_a.product((0...4).to_a, (0...2).to_a)

    assert_equal all, tried([3, 4, 2], 25)
    assert_equal all, tried([3, 4, 2], 24)
    assert_equal 23, tried([3, 4, 2], 23).uniq.size
    assert_empty tried([3, 4, 2], 23) - all
  end

  # A place is where an input stands in the whole list: the first field varies slowest.
  def test_a_place_is_that_of_the_whole_list
    all = (0...3).to_a.product((0...4).to_a, (0...2).to_a)

    assert_equal Inputs.places(24, 10).map { |place| all.fetch(place) }, tried([3, 4, 2], 10)
  end

  def test_a_higher_limit_only_adds_inputs
    [1, 7, 23].each { |limit| assert_equal tried([3, 4, 2], 23).first(limit), tried([3, 4, 2], limit) }
    assert_equal Inputs.places(250_000_000, 10_000).first(5_000), Inputs.places(250_000_000, 5_000)
  end

  # 5**40 inputs: a list of them, or of the values' combinations, would never end.
  def test_the_inputs_are_never_in_a_list
    given = (0...40).to_h { |at| [:"f#{at}", [0, 1, 2, 8, 9]] }
    inputs = Inputs.new(given, ids: [{}], limit: 100, chosen: {})

    assert_equal [5**40, 100, 100], [inputs.count, inputs.size, inputs.to_a.uniq.size]
    # With no limit in the way either: the first one is there before the others are made.
    assert_equal [0] * 40, Inputs.new(given, ids: [{}], limit: 5**40, chosen: {}).first.values
  end

  def test_the_default_is_10_000_and_a_search_at_the_limit_finishes
    assert_equal 10_000, BOUNDS.inputs

    whole = search(Cabins, steps: 1, inputs: 15_625)
    assert whole.exhausted
    assert_nil whole.in_part
    assert_empty whole.left_out

    part = search(Cabins, steps: 1, inputs: 15_624)
    refute part.exhausted
    refute part.stopped?
    assert_equal({ Cabins::Reserve => 15_625 }, part.left_out)
    assert_equal 1, part.steps_covered
  end

  def test_the_limit_is_for_each_aggregate_and_for_a_flow_for_each_state
    calls = made(Fleet, steps: 3, inputs: 20).group_by(&:first).transform_values { |found| found.map(&:last).uniq.sort }

    assert_equal [20, 40], calls.fetch(Fleet::Rate)
    # It asks for the ferry's id: 25 inputs for each ferry, and for the one that doesn't exist.
    assert_equal [20], calls.fetch(Fleet::Tour)
  end

  # Each aggregate gets the same chosen inputs, and as many calls as were told before they were made.
  def test_every_aggregate_gets_every_chosen_input
    given = { a: [0, 1, 2], b: [0, 1, 2, 8] }
    [5, 12].each do |limit|
      calls = Inputs.new(given, ids: [{ id: 1 }, { id: 2 }], limit:, chosen: {})
      first, second = calls.group_by { |call| call[:id] }.values.map { |some| some.map { |call| call.except(:id) } }

      assert_equal first, second
      assert_equal [limit, limit * 2], [first.uniq.size, calls.size]
    end
  end

  # With one ferry, Pair has 2 ids for each field, and with two ferries 3.
  def test_a_call_can_be_over_the_limit_in_some_states_only
    one = search(Fleet, steps: 2, per_kind: 1, inputs: 8)
    two = search(Fleet, steps: 3, per_kind: 2, inputs: 8)

    refute_includes one.left_out.keys, Fleet::Pair
    assert_equal 9, two.left_out.fetch(Fleet::Pair)
    assert_equal [4, 16], made(Fleet, steps: 3, inputs: 8).select { |called, _| called == Fleet::Pair }.map(&:last).uniq.sort
    # The most it had in a state, and not what it had last: with two ferries, Tour has 75.
    assert_equal 75, two.left_out.fetch(Fleet::Tour)
  end

  # From the empty system, Rate and Dock have no ferry to be called on. Tour is, with the id of one that doesn't exist.
  def test_a_call_that_is_never_made_leaves_nothing_out
    assert_equal [Fleet::Tour], search(Fleet, steps: 1, inputs: 1).left_out.keys
  end

  def test_a_search_in_part_says_so_in_words_of_its_own
    assert_equal <<~TEXT.chomp, search(Cabins, steps: 1).in_part.gsub("#{Cabins.name}::", "Cabins::")
      searched in part: some inputs were left out
        Cabins::Reserve: 10,000 of 15,625 inputs were tried.
        Every state reachable in up to 1 step with the inputs tried was checked, with at most 2 aggregates of each kind.
        Next: to try more, raise inputs: above 10,000 in pinky.yml.
    TEXT
    assert_nil search(Cabins, steps: 1).stopped_early
  end

  # Both are said, and lowering steps: no longer makes the search finish.
  def test_a_search_in_part_that_stops_early_says_both
    stopped = search(Cabins, steps: 3, states: 6, inputs: 1_000)

    assert stopped.stopped?
    refute stopped.exhausted
    assert_match(/\Asearched in part: /, stopped.in_part)
    assert_match(/\Astopped early: at 6 states/, stopped.stopped_early)
    assert_match(/reachable in up to 1 step with the inputs tried was checked/, stopped.stopped_early)
    assert_match(/The search then no longer stops early\.\z/, stopped.stopped_early)
  end

  # printfarm, on #289: of 1 step, only some states, and each with the inputs tried.
  def test_with_no_step_covered_both_blocks_say_with_the_inputs_tried
    stopped = search(Cabins, steps: 2, states: 1, inputs: 1_000)

    assert_equal 0, stopped.steps_covered
    [stopped.in_part, stopped.stopped_early].each do |said|
      assert_match(/No step was covered: only some of the states reachable in 1 step with the inputs tried were checked, /, said)
    end
    refute_match(/inputs tried/, search(Fleet, steps: 2, states: 1).stopped_early)
  end

  def test_every_searched_rule_says_which_inputs_were_left_out
    proved, searched = levels(Cabins, steps: 1).rules

    assert_equal %i[proved searched], [proved.level, searched.level]
    assert_equal "searched in part, up to 1 step, with 2 of each kind and a few sample values per field, " \
                 "and 10,000 of the 15,625 inputs of #{Cabins}::Reserve", searched.words
    assert_equal "proved", proved.words
  end

  def test_with_several_calls_a_level_names_the_largest_and_counts_the_others
    words = levels(Fleet, steps: 3, inputs: 8).search.words

    assert_match(/and 8 of the 75 inputs of #{Fleet}::Tour \(3 other calls were tried in part too\)\z/, words)
    assert_match(/\Asearched in part, and stopped early: at 3 states, every run of up to 1 step of 3 with the inputs tried, /,
                 levels(Fleet, steps: 3, inputs: 8, states: 3).search.words)
  end

  # storefront's case (#255): without the guard, six zeros break the flow's rule, and the search doesn't see it. So the
  # check must not say to remove it.
  def test_a_guard_that_only_a_left_out_input_reaches_is_never_to_be_removed
    said = never(levels(Cabins, steps: 1), :never_refuses)

    assert_equal 1, said.size
    assert_match(/\nNext: raise inputs: above 10,000 in pinky\.yml, since #{Cabins}::Reserve was tried in part\.\z/, said.first)
    refute_match(/remove|no higher bound/, said.first)
    assert_empty never(levels(Cabins, steps: 1, inputs: 15_625), :never_refuses)
    assert_empty search(Unguarded, steps: 1).findings
    refute_empty search(Unguarded, steps: 1, inputs: 15_625).findings
  end

  # With inputs: 1, the one input that docks isn't tried: nothing is seen of what comes after. Each says inputs: first, with
  # the call itself when it is over the limit.
  def test_everything_never_seen_names_inputs_first
    found = levels(Fleet, steps: 2, inputs: 1)
    said = %i[never_accepted never_reached never_moves].to_h { |what| [what, never(found, what)] }

    assert_match(/Dock accepted/, said[:never_accepted].join)
    assert_match(/to the status docked/, said[:never_reached].join)
    assert_match(/took the line `on Docked/, said[:never_moves].join)
    said.values.flatten.each { |message| assert_match(/\nNext: raise inputs: above 1 in pinky\.yml, since /, message) }
    said.values.flatten.grep(/Dock accepted|status docked|on Docked/).each { |message| assert_match(/since #{Fleet}::Dock was tried in part\./, message) }
    # The cause that a report says once for several of them.
    assert_equal [:inputs], found.vacuous.select { |one| one.evidence == :never_seen }.map { |one| one.cause.first }.uniq
    # A bound that is short too comes after it.
    assert_match(/tried in part\. If that doesn't help, raise steps: /, said[:never_reached].first)
  end

  def test_an_aggregate_never_created_names_inputs_first
    found = levels(Cabins, steps: 1, inputs: 1)
    said = never(found, :never_created) + never(found, :never_accepted)

    assert_equal 2, said.size
    said.each { |message| assert_match(/\nNext: raise inputs: above 1 in pinky\.yml, since #{Cabins}::Reserve was tried in part\.\z/, message) }
    # The reason of the flow's own rule has a next step too.
    assert_match(/\nNext: raise inputs: above 1 in pinky\.yml/, found.rules.find { |rule| rule.on == Cabins::Reserve }.reason)
  end

  # With field limits only, values: comes after inputs:, and only once.
  def test_field_limits_come_after_inputs
    said = never(levels(Cabins, steps: 1, inputs: 1, values: :field_limits), :never_accepted).first

    assert_match(/\nNext: raise inputs: above 1 in pinky\.yml, since .* tried in part\. If that doesn't help, a value between /, said)
    assert_equal 1, said.scan("values: field_limits_and_samples").size
  end

  # The values that some chosen input had, in any state: Tour is given more ids in later states, and other inputs.
  def test_the_values_tried_are_those_of_the_chosen_inputs_in_any_state
    first = search(Fleet, steps: 1, inputs: 2).coverage.tried.fetch(Fleet::Tour)
    later = search(Fleet, steps: 3, inputs: 2).coverage.tried.fetch(Fleet::Tour)

    assert_equal %i[speed comfort], first.keys
    assert_operator first.values.sum(&:size), :<, later.values.sum(&:size)
    first.each { |name, values| assert_empty values - later.fetch(name) }
    later.each_value { |values| assert_equal values.sort, values }
    assert_equal({ speed: [0, 1, 2, 8, 9], comfort: [0, 1, 2, 8, 9] }, search(Fleet, steps: 2).coverage.tried.fetch(Fleet::Tour))
  end

  # The proof's own search, the one that the levels are judged on, and the flows' inputs that it plays a creation with.
  def test_the_limit_holds_for_every_search_of_the_proof
    result = Pinky::Internal::Proof.run(Cabins, bounds: BOUNDS.with(steps: 1, inputs: 100), levels: BOUNDS.with(steps: 1, inputs: 50))

    assert_equal({ Cabins::Reserve => 15_625 }, result.search.left_out)
    assert_equal [50, { Cabins::Reserve => 15_625 }], [result.levels.search.inputs, result.levels.search.left_out]
    assert_equal 100, Search.new([], [Cabins::Reserve], BOUNDS.with(inputs: 100)).flow_calls(Cabins::Reserve, {}).size
  end

  def desk(inputs, **) = Pinky::Internal::Proof.run(Desk, bounds: BOUNDS.with(steps: 2, inputs:), **)
  def found(result) = result.claims.flat_map { |claim| claim.steps.flat_map(&:findings) }.uniq(&:kind)

  def test_what_only_the_proof_s_own_plays_left_out_counts_as_left_out
    assert_empty search(Desk, steps: 2, inputs: 100).left_out

    part = desk(100)
    assert_equal [:unconfirmed], found(part).map(&:kind)
    assert_equal [{ Desk::OpenBox => 225 }] * 2, [part.search.left_out, part.levels.search.left_out]
    assert_equal [false, false, false], [part.search.exhausted, part.levels.search.exhausted, part.search.stopped?]
    part.levels.rules.reject { |rule| rule.level == :proved }.each do |rule|
      assert_match(/\Asearched in part, .*, and 100 of the 225 inputs of #{Desk}::OpenBox\z/, rule.words)
    end

    whole = desk(225)
    assert_equal [:counterexample], found(whole).map(&:kind)
    assert_equal [{}, true, nil], [whole.search.left_out, whole.search.exhausted, whole.search.in_part]
  end

  def test_the_case_names_the_flow_that_the_proof_called_in_part
    message = found(desk(100)).first.message

    assert_match(/whatever a flow gives it\. The search may give a flow no input that leads there: raise inputs: above 100 in pinky\.yml, since #{Desk}::OpenBox was tried in part\.\z/, message)
    assert_equal 1, message.scan("raise inputs:").size
  end

  # The search itself left nothing out, so what it says of its states isn't only true of some inputs, and what it never saw
  # isn't hidden by the proof's plays.
  def test_a_search_that_left_nothing_out_is_not_said_to_have
    part = desk(100).search

    assert_equal <<~TEXT.chomp, part.in_part.gsub("#{Desk}::", "Desk::")
      searched in part: some inputs were left out
        Desk::OpenBox: at most 100 of 225 inputs were tried from one state, where the proof called it to look for a run that breaks a rule. The search itself left none out.
        Every state reachable in up to 2 steps was checked, with at most 2 aggregates of each kind.
        Next: to try more, raise inputs: above 100 in pinky.yml.
    TEXT
    assert_empty part.coverage.left_out
    assert_nil part.raise_inputs([Desk::OpenBox])
  end

  # A plain id gets one value for each kind of the whole search. The proof's plays once gave it only the kinds of the flows'
  # own parts: 4 inputs of Leave there, and 8 in the search. Guide fails for a size that the search doesn't try, so the
  # proof plays Leave.
  module Tours
    class Guided < Pinky::Event; end
    class Moored < Pinky::Event; end

    class Tour < Pinky::Aggregate
      field :size, Integer
      invariant("a tour has one guide", accept: :searched, because: "a trial") { |tour| tour.size == 1 }
      evolve { creates(Guided) { |_| new(size: 1) } }
    end

    class Boat < Pinky::Aggregate
      evolve { creates(Moored) { |_| new } }
    end

    class Moor < Pinky::Operation
      creates Boat
      emits Moored
      def decide(_input) = [Moored.new]
    end

    class Guide < Pinky::Operation
      creates Tour
      emits Guided
      input do
        field :about, Pinky::Id
        field :size, Integer
      end
      def decide(input) = input.size == 7 ? raise("no seven") : [Guided.new]
    end

    class Leave < Pinky::Flow
      part Guide
    end

    extend Pinky::BoundedContext
    exposes :moor, :leave
    exposes :guide, to: :flows
  end

  def test_the_proof_s_plays_give_a_plain_id_every_kind_of_the_search
    result = Pinky::Internal::Proof.run(Tours, bounds: BOUNDS.with(steps: 1, inputs: 1))

    assert_equal [{ Tours::Leave => 8 }] * 2, [result.search.coverage.left_out, result.search.plays]
  end

  # The levels can rest on a search that was already run, or on one with a limit of its own.
  def test_the_plays_count_on_whichever_search_the_levels_rest_on
    given = desk(100, levels: search(Desk, steps: 2, inputs: 100))
    assert_equal [{ Desk::OpenBox => 225 }, false], [given.levels.search.left_out, given.levels.search.exhausted]

    [[100, 225], [225, 100]].each do |own, judged|
      result = desk(own, levels: BOUNDS.with(steps: 2, inputs: judged)) # the plays take the higher of the two
      assert_equal [[:counterexample], {}], [found(result).map(&:kind), result.levels.search.left_out]
    end
  end

  # Whether the proof plays a flow depends on Z3's answer. When its clock ran out there is no answer at all, so no report
  # says that a call was tried whole because of it.
  def test_a_clock_that_ran_out_leaves_no_answer
    Dir.mktmpdir do |folder|
      silent = "#{folder}/z3"
      File.write(silent, "#!/bin/sh\nexec sleep 60\n", perm: 0o755)
      result = desk(100, solver: { command: silent, timeout: 0.1 })

      assert_equal "Z3 took more than 0.1 seconds", result.levels.unsteady.reason
      assert_empty result.search.left_out
    end
  end
end
