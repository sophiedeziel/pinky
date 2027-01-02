# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "pinky-cli"

# Comparing two contracts (#27; RFC 0008, "Comparing two contracts"; RFC 0012, "In the contract"; RFC 0016, "The ratchet"
# and "Constants and limits, without a spec"; RFC 0017, "In `pnk diff`"). Each kind of change comes with its control.
class ContractComparisonTest < Minitest::Test
  Contract = Pinky::Internal::Contract
  Comparison = Contract::Comparison

  def field(name, type = "Integer", **more) = Contract::Field.new(name:, type:, of: nil, min: nil, max: nil, tried: nil, not_allowed: nil).with(**more)
  def guard(sentence, refusal, operation: "Orders::Place", statuses: nil) = Contract::Guard.new(operation:, sentence:, refusal:, statuses:)
  def rule(sentence, level = "proved", on: "Order", kind: "invariant", **more) = Contract::Rule.new(on:, kind:, sentence:, level:, refusal: nil, accept: nil, because: nil).with(**more)

  PLACE = { name: "place", kind: "operation", to: "everyone", inputs: [], answers: [], guards: [], refusals: ["invalid_input"], parts: nil, answered: nil }.freeze
  SEARCH = Contract::Search.new(steps: 5, per_kind: 2, states: 200_000, inputs: 10_000, values: "field_limits_and_samples", exhausted: true, steps_covered: 5)

  def place(**more) = Contract::Call.new(**PLACE, **more)

  def orders(calls: [], rules: [], search: SEARCH, constants: [], aggregates: [], events: [], name: "Orders")
    Contract.new(format: 2, module: name, calls:, rules:, search:, constants:, aggregates:, events:)
  end

  def changes(before, after) = Comparison.new(before, after).changes
  def between(before, after) = changes(orders(calls: [before]), orders(calls: [after]))
  def kinds(changes) = changes.map(&:kind)
  def searched(**more) = changes(orders, orders(search: SEARCH.with(**more)))

  def test_no_difference_is_no_change
    same = orders(calls: [place(inputs: [field("units", min: 1, tried: [1, 2])])], rules: [rule("a"), rule("b", "searched")])

    assert_empty changes(same, same)
    # The words that tell a reader what no contract shows.
    ["guard made stricter", "rule loosened", "where in a listing", "message", "next step", "constant that isn't written out", "a method of the app computes", "what an operation does with its inputs", "which events it emits"].each { |gap| assert_includes Comparison::GAP, gap }
  end

  def test_a_call_that_is_gone_or_renamed_breaks_and_a_new_one_does_not
    assert_equal %i[breaking], kinds(changes(orders(calls: [place]), orders))
    assert_equal %i[compatible], kinds(changes(orders, orders(calls: [place])))
    assert_equal %i[breaking compatible], kinds(between(place, place(name: "put")))
  end

  def test_who_may_use_a_call
    assert_equal %i[breaking], kinds(between(place, place(to: "flows")))
    assert_equal %i[breaking], kinds(between(place(to: "flows"), place))
  end

  def test_an_input_that_is_new_or_gone_breaks
    one = place(inputs: [field("units")])

    assert_equal %i[breaking], kinds(between(place, one))
    assert_equal %i[breaking], kinds(between(one, place))
  end

  def test_a_tighter_limit_breaks_and_a_looser_one_does_not
    limits = ->(**more) { place(inputs: [field("units", **more)]) }

    [[{ min: 1 }, { min: 2 }], [{ max: 9 }, { max: 8 }], [{}, { min: 1 }], [{}, { max: 9 }]].each do |loose, tight|
      assert_equal %i[breaking], kinds(between(limits[**loose], limits[**tight])), [loose, tight].inspect
      assert_equal %i[compatible], kinds(between(limits[**tight], limits[**loose])), [tight, loose].inspect
    end
  end

  def test_a_type_that_takes_less_breaks_and_an_id_that_takes_any_kind_does_not
    id = ->(of) { place(inputs: [field("target", "Pinky::Id", of:)]) }

    assert_equal %i[breaking], kinds(between(place(inputs: [field("units")]), place(inputs: [field("units", "String")])))
    assert_equal %i[breaking], kinds(between(id[nil], id["Orders::Order"]))
    assert_equal %i[breaking], kinds(between(id["Orders::Order"], id["Orders::Item"]))
    assert_equal %i[compatible], kinds(between(id["Orders::Order"], id[nil]))
  end

  def test_an_answer_that_is_gone_or_of_another_type_breaks_and_a_new_one_does_not
    one = place(answers: [field("number")])

    assert_equal %i[breaking], kinds(between(one, place))
    assert_equal %i[breaking], kinds(between(one, place(answers: [field("number", "String")])))
    assert_equal %i[compatible], kinds(between(place, one))
  end

  # A new guard under an old code, too.
  def test_a_new_guard_breaks_and_one_that_is_gone_does_not
    one = place(guards: [guard("it is open", "closed")], refusals: %w[invalid_input closed])
    two = place(guards: [guard("it is open", "closed"), guard("it is Monday", "closed")], refusals: %w[invalid_input closed])

    assert_equal %i[breaking], kinds(between(one, two))
    assert_equal %i[compatible], kinds(between(two, one))
  end

  def test_a_reworded_guard_or_rule_shows_as_one_gone_and_one_new
    was, now = ["it is open", "the shop is open"].map { |said| place(guards: [guard(said, "closed")]) }

    assert_equal %i[breaking compatible], kinds(between(was, now))
    assert_equal %i[weakening compatible], kinds(changes(orders(rules: [rule("a")]), orders(rules: [rule("b")])))
  end

  def test_the_statuses_that_a_machine_lets_through
    open, both = [%w[open], %w[held open]].map { |statuses| place(guards: [guard("the order's status allows it", "closed", statuses:)]) }

    assert_equal %i[breaking], kinds(between(both, open))
    assert_equal %i[compatible], kinds(between(open, both))
  end

  def test_a_guard_with_the_words_of_the_machine_s_own_is_another_one
    machine, written = guard("it allows it", "closed", statuses: %w[open]), guard("it allows it", "closed")

    assert_equal %i[compatible], kinds(between(place(guards: [machine, written]), place(guards: [written])))
    assert_equal %i[breaking compatible], kinds(between(place(guards: [machine]), place(guards: [written])))
  end

  def test_a_refusal_code_that_is_new_renamed_or_judged_in_another_order_breaks_and_one_that_is_gone_does_not
    refusing = ->(*codes) { place(refusals: ["invalid_input", *codes]) }

    assert_equal %i[breaking], kinds(between(refusing["full"], refusing["full", "late"]))
    assert_equal %i[breaking], kinds(between(refusing["full", "late"], refusing["late", "full"]))
    assert_equal %i[breaking compatible], kinds(between(refusing["full"], refusing["no_place"]))
    assert_equal %i[compatible], kinds(between(refusing["full", "late"], refusing["late"]))
  end

  def test_a_code_of_a_flow_that_is_judged_at_fewer_points_does_not_break
    twice, once = [%w[invalid_input not_found full not_found], %w[invalid_input not_found full]].map { |refusals| place(refusals:) }

    assert_equal %i[compatible], kinds(between(twice, once))
    # Only the code that lost a point, and not the others.
    assert_match(/refuses with :not_found at fewer points/, between(twice, once).first.message)
    assert_equal %i[breaking], kinds(between(once, twice))
    assert_match(/can now refuse with :not_found at more points/, between(once, twice).first.message)
  end

  # The guard is a flow's, and the rule it protected is another module's.
  def test_a_guard_that_is_gone_shows_the_rules_that_name_its_code
    guarded = place(kind: "flow", parts: [], guards: [guard("there are rides", "no_rides", operation: "Passes::UseRides")], refusals: %w[invalid_input no_rides])
    passes = orders(name: "Passes", rules: [rule("never below zero", on: "Pass", refusal: "no_rides"), rule("a pass has a name", on: "Pass", refusal: "no_name")])
    before = { "Orders" => orders(calls: [guarded], rules: [rule("not its rule", refusal: "no_rides")]), "Passes" => passes }
    after = { **before, "Orders" => before["Orders"].with(calls: [place(kind: "flow", parts: [])]) }
    changes = Comparison.of_app(before, after)

    assert_equal %i[compatible compatible], kinds(changes)
    changes.each { |change| assert_equal [["Passes", "never below zero"]], change.related.map { |related| [related.module, related.rule.sentence] } }
  end

  def test_a_rule_that_is_gone_or_lower_is_weaker_and_a_new_or_stronger_one_is_not
    proved, searched, runtime = %w[proved searched runtime].map { |level| orders(rules: [rule("a", level)]) }

    [[proved, searched], [searched, runtime], [proved, runtime], [proved, orders]].each do |strong, weak|
      assert_equal %i[weakening], kinds(changes(strong, weak))
      assert_equal %i[compatible], kinds(changes(weak, strong))
    end
  end

  # #112: "searched" says the bounds of the search on that side, in the words of pnk check. Its twin: the other levels have none.
  def test_searched_says_its_bounds
    words = ->(before, after) { changes(before, after).map(&:message) }
    proved, searched = %w[proved searched].map { |level| orders(rules: [rule("a", level)]) }
    bounds = "searched up to 5 steps, with 2 of each kind and a few sample values per field"

    assert_equal ["the invariant \"a\" was proved, and is now #{bounds}"], words.(proved, searched)
    assert_equal ["the invariant \"a\" was #{bounds}, and is now proved"], words.(searched, proved)
    assert_equal ["the invariant \"a\" was #{bounds}, and is now runtime"], words.(searched, orders(rules: [rule("a", "runtime")]))
    assert_equal ["the invariant \"a\" is new, and #{bounds}", "the invariant \"b\" is new, and proved"],
                 words.(orders, orders(rules: [rule("a", "searched"), rule("b")]))

    stopped = orders(rules: [rule("a", "searched")], search: SEARCH.with(states: 10_000, exhausted: false, steps_covered: 3, values: "field_limits"))
    assert_includes words.(proved, stopped), "the invariant \"a\" was proved, and is now searched, stopped early: at 10,000 states, every run of up to 3 steps of 5, " \
                                             "with 2 of each kind and each input with two limits tried at those limits only"
    # Each side says its own search.
    assert_includes words.(orders, stopped), "the invariant \"a\" is new, and searched, stopped early: at 10,000 states, every run of up to 3 steps of 5, " \
                                             "with 2 of each kind and each input with two limits tried at those limits only"
    assert_includes words.(stopped, proved), "the invariant \"a\" was searched, stopped early: at 10,000 states, every run of up to 3 steps of 5, " \
                                             "with 2 of each kind and each input with two limits tried at those limits only, and is now proved"
    in_part = orders(calls: [place(in_part: true)], rules: [rule("a", "searched")], search: SEARCH.with(exhausted: false))
    assert_includes words.(proved, in_part), "the invariant \"a\" was proved, and is now searched in part, up to 5 steps, " \
                                             "with 2 of each kind and a few sample values per field, and 10,000 of the inputs of Orders.place"
    # A choice of values that this version doesn't know isn't put into words it doesn't have.
    assert_includes words.(proved, orders(rules: [rule("a", "searched")], search: SEARCH.with(values: "some later choice"))), "the invariant \"a\" was proved, and is now searched"
  end

  # #161: the same sentence on two aggregates is two rules.
  def test_a_rule_is_known_by_what_declares_it_too
    both = orders(rules: [rule("never negative", on: "Balance"), rule("never negative", on: "Gift")])
    change, = changes(both, orders(rules: [rule("never negative", on: "Balance")]))

    assert_equal [:weakening, "Orders: Gift"], [change.kind, change.where]
  end

  def test_a_level_that_this_version_does_not_know_is_never_a_pass
    known, unknown = %w[proved blessed].map { |level| orders(rules: [rule("a", level)]) }

    [[known, unknown], [unknown, known], [unknown, unknown], [orders, unknown]].each do |before, after|
      changes = changes(before, after)
      assert_equal %i[weakening], kinds(changes)
      assert_match(/a level this version of Pinky doesn't know/, changes.first.message)
    end
  end

  def test_an_accepted_level_is_shown
    accepting = orders(rules: [rule("a", accept: "searched", because: "for now")])

    assert_equal %i[shown], kinds(changes(orders(rules: [rule("a")]), accepting))
  end

  def test_a_lower_bound_or_fewer_steps_covered_is_weaker_and_a_higher_one_is_not
    { steps: [4, 6], per_kind: [1, 3], states: [10, 300_000], steps_covered: [4, 6] }.each do |bound, (lower, higher)|
      assert_equal %i[weakening], kinds(searched(bound => lower)), bound
      assert_equal %i[compatible], kinds(searched(bound => higher)), bound
    end
    # RFC 0012: raising steps: is no weakening when the search then stops with as many covered.
    assert_equal %i[shown compatible], kinds(searched(steps: 6, exhausted: false))
  end

  # Even when it then covers more steps.
  def test_field_limits_in_place_of_samples_is_weaker_and_the_other_way_is_not
    limits = SEARCH.with(values: "field_limits", steps_covered: 8)

    assert_equal %i[weakening compatible], kinds(changes(orders, orders(search: limits)))
    assert_equal %i[compatible], kinds(changes(orders(search: SEARCH.with(values: "field_limits")), orders))
    assert_equal %i[weakening], kinds(searched(values: "some later choice"))
  end

  # #145: the table of RFC 0016, "The ratchet".
  def test_a_value_that_is_allowed_and_no_longer_tried_is_weaker
    units = ->(max, tried, not_allowed = nil) { place(inputs: [field("units", min: 1, max:, tried:, not_allowed:)]) }
    ten = units[10, [1, 2, 9, 10]]
    changes = changes(orders(calls: [ten], rules: [rule("a")]), orders(calls: [units[20, [1, 2, 19, 20]]], rules: [rule("a")]))

    assert_equal %i[weakening compatible compatible], kinds(changes)
    assert_match(/no longer tries 9, 10 for the input units/, changes.first.message)
    assert_equal ["a"], changes.first.related.map { |related| related.rule.sentence }
    # Every value is kept.
    assert_equal %i[compatible compatible], kinds(between(ten, units[20, [1, 2, 9, 10, 19, 20]]))
    # The limits no longer allow them, and the file remembers.
    two = units[2, [1, 2], [9, 10]]
    assert_equal %i[breaking], kinds(between(ten, two))
    assert_equal %i[breaking weakening], kinds(between(ten, units[2, [1, 2]]))
    # From 10 to 2, and then to 20.
    assert_equal %i[weakening compatible compatible], kinds(between(two, units[20, [1, 2, 19, 20]]))
  end

  def test_the_rules_of_every_linked_module_are_named_when_a_value_is_lost
    linked = place(kind: "flow", parts: [Contract::Part.new(operation: "Passes::UseRides", takes: [], refusals: [])])
    app = ->(tried) do
      { "Orders" => orders(calls: [linked], rules: [rule("an order's")]), "Alone" => orders(name: "Alone", rules: [rule("not linked")]),
        "Passes" => orders(name: "Passes", calls: [place(inputs: [field("rides", tried:)])], rules: [rule("a pass's")]) }
    end
    change, = Comparison.of_app(app[[0, 1]], app[[0]])

    assert_equal ["an order's", "a pass's"], change.related.map { |related| related.rule.sentence }
  end

  # RFC 0019, with #149's two cases and the control. `answers` are those of the look-up, and `inputs` those of the flow.
  def checkout(inputs, answers, rate)
    takes = [Contract::Taken.new(name: "rate", input: nil, part: nil, answer: nil, **rate)]
    place(name: "checkout", kind: "flow", inputs: inputs.map { |name| field(name) }, answers: answers.map { |name| field(name) },
          parts: [Contract::Part.new(operation: "Quotes::Lookup", takes: [], refusals: []), Contract::Part.new(operation: "Orders::Place", takes:, refusals: [])])
  end

  # What a part asks of an answer that could fail it.
  def test_what_a_part_asks_of_an_earlier_answer
    asking = ->(**asked) { checkout(%w[quote_id], [], { **ANSWERED, **asked }) }

    [[{}, { max: 9 }], [{ max: 9 }, { max: 8 }], [{ min: 1 }, { min: 2 }], [{}, { type: "Integer" }], [{}, { of: "Orders::Order" }]].each do |less, more|
      assert_equal %i[breaking], kinds(between(asking[**less], asking[**more])), [less, more].inspect
      assert_equal %i[compatible], kinds(between(asking[**more], asking[**less])), [more, less].inspect
    end
    assert_equal %i[breaking], kinds(between(asking[of: "Orders::Order"], asking[of: "Orders::Item"]))
  end

  # RFC 0025: what is gone is breaking, whatever is new beside it.
  def test_a_part_that_stops_taking_a_value_breaks_and_one_that_starts_is_not_judged
    takes = checkout(%w[rate], [], CALLER)
    ignores = takes.with(parts: [takes.parts.first, takes.parts.last.with(takes: [])])

    renamed = takes.with(parts: [takes.parts.first, takes.parts.last.with(takes: [takes.parts.last.takes.first.with(name: "price")])])

    assert_equal %i[breaking], kinds(between(takes, ignores))
    assert_equal %i[breaking not_judged], kinds(between(takes, renamed))
    assert_equal %i[not_judged], kinds(between(ignores, takes))
  end

  def test_a_part_that_is_gone_breaks_and_a_new_one_is_not_judged
    two = checkout(%w[rate], [], CALLER)
    one = two.with(parts: [two.parts.last])
    twice = two.with(parts: [two.parts.first, two.parts.first, two.parts.last])

    assert_equal %i[breaking not_judged], kinds(between(two, one))
    assert_equal %i[not_judged], kinds(between(one, two))
    assert_includes between(two, one).map(&:message), "its part Quotes::Lookup is gone"
    # No file tells which of the two it is.
    assert_includes between(twice, two).map(&:message), "one of its 2 parts Quotes::Lookup is gone"
    thrice = two.with(parts: [two.parts.first, *twice.parts])
    assert_includes between(thrice, two).map(&:message), "2 of its 3 parts Quotes::Lookup are gone"
    assert_includes between(twice, one).map(&:message), "its 2 parts Quotes::Lookup are gone"
    assert_equal %i[breaking not_judged], kinds(between(two, two.with(parts: [two.parts.first.with(operation: "Quotes::Find"), two.parts.last])))
  end

  # The sources of a flow's values have nothing to be compared with.
  def test_an_operation_that_becomes_a_flow_is_not_judged_and_a_listing_that_becomes_one_breaks
    flow = place(kind: "flow", parts: [])

    assert_equal %i[not_judged], kinds(between(place, flow))
    assert_equal %i[breaking], kinds(between(place(kind: "listing"), flow))
  end

  # RFC 0025: every part is gone, whatever the operation does in their place.
  def test_a_flow_that_becomes_an_operation_loses_every_part
    flow = place(kind: "flow", parts: %w[Stock::Hold Stock::Take Stock::Hold].map { |name| Contract::Part.new(operation: name, takes: [], refusals: []) })
    changes = between(flow, place)

    assert_equal ["its 2 parts Stock::Hold are gone", "its part Stock::Take is gone"],
                 changes.select { |change| change.kind == :breaking }.map(&:message)
    assert_equal ["it was a flow, and is now an operation: the same call may now mean something else"], changes.reject { |change| change.kind == :breaking }.map(&:message)
    # With no part in the file, it still says that the call changed.
    assert_equal %i[not_judged], kinds(between(flow.with(parts: []), place))
    assert_empty between(place, place)
  end

  # The flow's own list is the same.
  def test_a_code_that_goes_from_one_part_to_another_breaks
    refusing = ->(one, two) { checkout(%w[rate], [], CALLER).then { |flow| flow.with(parts: [flow.parts[0].with(refusals: one), flow.parts[1].with(refusals: two)]) } }

    assert_equal %i[breaking breaking], kinds(between(refusing[%w[not_found], []], refusing[[], %w[not_found]]))
  end

  CALLER = { from: "caller", input: "rate" }.freeze
  ANSWERED = { from: "Quotes::Lookup", part: 1, answer: "rate" }.freeze

  def test_an_input_that_an_earlier_part_now_answers_is_gone_and_breaks
    changes = between(checkout(%w[quote_id rate], %w[merchant], CALLER), checkout(%w[quote_id], %w[merchant rate], ANSWERED))

    assert_equal %i[breaking breaking compatible], kinds(changes)
  end

  def test_an_input_that_stays_and_is_no_longer_used_breaks
    changes = between(checkout(%w[quote_id rate], %w[merchant], CALLER), checkout(%w[quote_id rate], %w[merchant rate], ANSWERED))

    assert_equal %i[breaking compatible], kinds(changes)
    assert_equal "Orders::Place takes rate from what Quotes::Lookup answers as rate, and it came from the caller's rate: " \
                 "the same call may now mean something else", changes.first.message
  end

  # RFC 0019, "What `pnk diff` says": where to rename depends on what the part that answers takes.
  def test_a_moved_value_says_how_to_move_it_back
    caller, moved = [CALLER, ANSWERED].map { |rate| checkout(%w[quote_id rate], [], rate) }
    said = ->(before, after) { between(before, after).find { |change| change.message.include?("takes rate from") }.next_step }

    assert_equal "to keep the caller's rate, rename rate of Quotes::Lookup in the flow: part Quotes::Lookup, rate: :another_name. " \
                 "Then run pnk check and pnk diff again. If the two are always equal, say so in the pull request.", said[caller, moved]
    taking = moved.with(parts: [moved.parts[0].with(takes: [Contract::Taken.new(name: "rate", from: "caller", input: "rate")]), moved.parts[1]])
    assert_equal "to keep the caller's rate, rename rate of Quotes::Lookup in its answers. One that emits has it from its event, " \
                 "and one that reads from its aggregate, where a method can give it another name. Then run pnk check and pnk diff again. If the two are always equal, say so in the pull request.", said[caller, taking]
    # No new answer moved it: from a part to the caller, or from one input to another.
    other = checkout(%w[quote_id rate], [], { **CALLER, input: "quote_id" })
    # Nor when the flow used that answer already, or no longer has the part that the value came from.
    used = ->(rate) { checkout(%w[quote_id rate], [], rate).then { |flow| flow.with(answers: [field("rate")], answered: [Contract::Taken.new(name: "rate", **ANSWERED)]) } }
    from = ->(operation) { moved.with(parts: [moved.parts[0].with(operation:), moved.parts[1].with(takes: [moved.parts[1].takes[0].with(from: operation)])]) }
    [[moved, caller], [caller, other], [used[CALLER], used[ANSWERED]], [from["Quotes::Old"], from["Quotes::New"]]].each { |before, after| assert_match(/\Amake sure that every caller still means the same/, said[before, after]) }
  end

  # `parts` are operations with the flow's name for the rate that each answers, and Place takes the last "rate" of them.
  def rated(*parts)
    from = ->(at, name) { Contract::Taken.new(name:, from: parts[at][0], part: at + 1, answer: "rate") }
    last = parts.rindex { |_, name| name == "rate" }
    answered = parts.each_index.to_h { |at| [parts[at][1], from[at, parts[at][1]]] }
    place(name: "checkout", kind: "flow", inputs: [field("quote_id")], answers: answered.keys.map { |name| field(name) }, answered: answered.values,
          parts: [*parts.map { |operation, _| Contract::Part.new(operation:, takes: [], refusals: []) }, Contract::Part.new(operation: "Orders::Place", takes: [from[last, "rate"]], refusals: [])])
  end

  # chirp, on #322: following a rename that doesn't lead back broke the call further.
  def test_a_value_that_moved_from_part_to_part
    lookup, tax = ["Quotes::Lookup", "rate"], ["Quotes::Tax", "rate"]
    renamed = ["Quotes::Lookup", "other"]
    said = ->(before, after) { between(rated(*before), rated(*after)).find { |change| change.message.include?("takes rate from") }.next_step }
    general = /\Amake sure that every caller still means the same/

    assert_match(/\Aif Quotes::Lookup still answers rate, to keep what Quotes::Lookup answers as rate, rename rate of Quotes::Tax in the flow: part Quotes::Tax, rate: :another_name\. If not, answer it there again first\. Then run pnk check and pnk diff again\. If the two/, said[[lookup], [lookup, tax]])
    # Another part of the same operation: which line it is.
    assert_match(/rename rate of Quotes::Lookup in the flow, at its part 2: part Quotes::Lookup, rate: :another_name\./, said[[lookup], [lookup, lookup]])
    # The old answer has another name now, comes after the new one, or is gone with its part.
    assert_match(general, said[[lookup], [renamed, tax]])
    assert_match(general, said[[lookup, lookup], [lookup, renamed]])
    assert_match(general, said[[lookup], [tax]])
    before, after = rated(lookup), rated(tax)
    late = after.with(parts: [*after.parts, before.parts[0], Contract::Part.new(operation: "Quotes::Last", takes: [], refusals: [])],
                      answered: [Contract::Taken.new(name: "rate", from: "Quotes::Last", part: 4, answer: "rate")])
    assert_match(general, between(before, late).find { |change| change.message.include?("Place takes rate from") }.next_step)
    # Two that changed places: the one that is first now is hidden.
    assert_match(/\Aif Quotes::Tax still answers rate, .* rename rate of Quotes::Lookup in the flow: /, said[[lookup, tax], [tax, lookup]])
  end

  # RFC 0022, "What this costs".
  def test_a_constant_that_is_not_written_out_says_so_the_first_time_only
    constant = ->(value) { orders(constants: [Contract::Constant.new(name: "KEY", value:)]) }
    out, not_out = constant["1"], constant[Contract::NOT_WRITTEN_OUT]

    [[orders, not_out], [out, not_out]].each { |before, after| assert_match(/\Anothing, unless its value should be written out/, changes(before, after).first.next_step) }
    [[orders, out], [not_out, out], [not_out, orders]].each { |before, after| assert_equal [nil], changes(before, after).map(&:next_step) }
  end

  def test_a_new_answer_that_no_later_part_uses_is_compatible
    assert_equal %i[compatible], kinds(between(checkout(%w[quote_id rate], [], CALLER), checkout(%w[quote_id rate], %w[merchant], CALLER)))
  end

  # Also when what the parts take stays where it was.
  def test_an_answer_of_a_flow_that_comes_from_another_part_breaks
    answering = ->(part) { checkout(%w[rate], %w[rate], CALLER).with(answered: [Contract::Taken.new(name: "rate", from: "Quotes::Lookup", part:, answer: "rate")]) }
    twice = ->(part) { answering[part].then { |flow| flow.with(parts: [flow.parts[0], flow.parts[0]]) } }
    changes = between(twice[1], twice[2])

    assert_equal %i[breaking], kinds(changes)
    assert_match(/answers rate from what Quotes::Lookup \(2\) answers as rate, and it came from what Quotes::Lookup answers as rate/, changes.first.message)
    assert_empty between(twice[2], twice[2])
  end

  # #221: a part that has no code left.
  def test_a_part_that_refuses_with_nothing_any_more_says_so
    refusing = ->(one, two) { checkout(%w[rate], [], CALLER).then { |flow| flow.with(parts: [flow.parts[0].with(refusals: one), flow.parts[1].with(refusals: two)]) } }

    assert_includes between(refusing[%w[not_found], []], refusing[[], %w[not_found]]).map(&:message), "Quotes::Lookup refused with :not_found, which another part of the flow does now"
  end

  def test_the_parts_of_a_flow_in_another_order_are_not_judged
    flow = checkout(%w[quote_id rate], [], CALLER)

    assert_equal %i[not_judged], kinds(between(flow, flow.with(parts: flow.parts.reverse)))
  end

  def test_constants_fields_moves_and_events_are_shown_and_never_judged
    machine = ->(to) { Contract::Machine.new(name: "status", refusal: "closed", moves: [Contract::Move.new(event: "Sent", from: "open", to:, refusal: nil)]) }
    order = ->(max, to) { Contract::Aggregate.new(name: "Order", fields: [field("units", max:)], machine: machine[to]) }
    event = ->(*names) { Contract::Event.new(name: "Placed", fields: names.map { |name| field(name) }) }

    { constants: [[Contract::Constant.new(name: "MOST", value: "10")], [Contract::Constant.new(name: "MOST", value: "20")]],
      aggregates: [[order[10, "sent"]], [order[20, "sent"]]], events: [[event["units"]], [event["units", "rate"]]] }.each do |part, (before, after)|
      assert_equal %i[shown], kinds(changes(orders(part => before), orders(part => after))), part
      assert_equal %i[shown], kinds(changes(orders(part => before), orders)), part
      assert_empty changes(orders(part => before), orders(part => before)), part
    end
    assert_equal %i[shown shown], kinds(changes(orders(aggregates: [order[10, "sent"]]), orders(aggregates: [order[10, "gone"]])))
  end

  # The inputs in another order and a constant, each alone and then together.
  def test_an_order_that_changed_is_named_beside_another_change
    one, two = field("units"), field("rate")
    before = orders(calls: [place(inputs: [one, two])])
    turned = before.with(calls: [place(inputs: [two, one])])
    constant = { constants: [Contract::Constant.new(name: "MOST", value: "10")] }
    order, most = changes(before, turned), changes(before, before.with(**constant))

    assert_equal ["the order of its inputs was units, rate, and is now rate, units"], order.map(&:message)
    assert_equal %i[shown], kinds(most)
    assert_equal order + most, changes(before, turned.with(**constant))
  end

  # RFC 0023, "In the contract, and in `pnk diff`". A call with a number and a plain id, tried whole or in part.
  def units(tried = [1, 2], given: nil, **more) = field("units", min: 1, tried:, given:, **more)
  def any(kinds = %w[Orders::Order]) = field("about", "Pinky::Id", kinds:)
  def whole(*inputs) = place(inputs: inputs.empty? ? [units, any] : inputs)
  def in_part(*inputs) = place(in_part: true, inputs: inputs.empty? ? [units(given: 2), any] : inputs)

  # The changes of a call, and of a search that left inputs out when one of its calls was in part.
  def tried(before, after, was: {}, now: {})
    changes(*[[before, was], [after, now]].map { |call, more| orders(calls: [call], search: SEARCH.with(exhausted: !call.in_part, **more)) })
  end

  def only(changes) = changes.size == 1 ? changes.first : flunk("not one change: #{changes.map(&:message)}")
  def on_the_call(changes) = changes.reject { |change| change.where == "Orders: search" }

  def test_a_lower_bound_on_inputs_is_a_weakening
    assert_equal %i[weakening], kinds(searched(inputs: 9_999))
    assert_equal %i[compatible], kinds(searched(inputs: 10_001))
  end

  def test_a_call_newly_in_part_is_a_weakening_when_what_it_is_given_changed
    more = in_part(units([1, 2, 8], given: 3), any)
    { in_part(units(given: 2), any, field("rate", tried: [1], given: 1)) => /it has the new field rate/, in_part(units(given: 2)) => /no longer has the field about/,
      more => /units was given 2 values, and is now given 3/, in_part(units(given: 2), any(%w[Orders::Order Orders::Item])) => /about was given the kinds Orders::Order, and is now given Orders::Order, Orders::Item/,
      in_part(any, units(given: 2)) => /its fields are in another order/ }.each do |after, words|
      [{}, { steps: 6, steps_covered: 6 }, { inputs: 20_000 }].each do |now|
        weaker = tried(whole, after, now:).find { |change| change.kind == :weakening } || flunk("no weakening: #{words}")
        assert_match(/\Anone of its inputs was left out, and now some are: .*#{words}/, weaker.message)
        assert_equal "ask for less in this call, or raise inputs: in pinky.yml.", weaker.next_step
      end
    end
  end

  # Only higher bounds: no run is lost, so no line of the comparison is a weakening, the one about the search too.
  def test_a_call_newly_in_part_by_higher_bounds_alone_is_no_weakening
    [{ steps: 6, steps_covered: 6 }, { per_kind: 3 }].each do |now|
      found = tried(whole, in_part, now:)

      refute_includes kinds(found), :weakening
      assert_equal [:shown], kinds(on_the_call(found))
      assert_match(/only the ids that exist there, or inputs:, can have changed that/, only(on_the_call(found)).message)
      assert_match(/it finished, and now it covered every step, but left inputs out of place$/, found.map(&:message).join("\n"))
      refute_match(/stopped early/, found.map(&:message).join("\n"))
    end
    # The control: it then covers fewer steps, and that is one.
    assert_includes kinds(tried(whole, in_part, now: { steps: 6, steps_covered: 4 })), :weakening
  end

  def test_a_call_in_part_both_times_whose_inputs_changed_is_shown_with_its_next_step
    { in_part(units([1, 2, 8], given: 3), any) => /units was given 2 values, and is now given 3/, in_part(any, units(given: 2)) => /another order/,
      in_part(units(given: 2), any(%w[Orders::Item Orders::Order])) => /about was given the kinds/,
      in_part(units([3, 4], given: 2, min: 3, not_allowed: [1, 2]), any) => /units has other limits, so other values/ }.each do |after, words|
      said = tried(in_part, after).find { |change| change.message.start_with?("it is tried in part") } || flunk("not said: #{words}")

      assert_equal :shown, said.kind
      assert_match(words, said.message)
      assert_equal "if a search found a run with this call that broke a rule, write that run as a test.", said.next_step
      refute_includes kinds(tried(in_part, after)), :weakening
    end
    assert_empty tried(in_part, in_part)
  end

  # RFC 0016's rule stays, and here the setting may give the value back.
  def test_an_allowed_value_that_no_chosen_input_has_is_a_weakening_that_names_inputs
    lost = tried(in_part, in_part(units([1], given: 2), any))

    assert_match(/no longer tries 2 for the input units, which its limits allow\z/, only(lost).message)
    assert_match(/\Araise inputs: in pinky\.yml, /, only(lost).next_step)
    assert_equal [:weakening], kinds(lost)
    assert_nil only(tried(whole, whole(units([1]), any))).next_step
  end

  def test_going_back_to_samples_is_shown_for_a_call_in_part_both_times_only
    limits = { values: "field_limits" }
    more = in_part(units([1, 2, 8], given: 3), any)

    assert_equal %i[shown], kinds(tried(in_part, more, was: limits)).uniq
    assert_equal %i[compatible], kinds(tried(whole, whole(units([1, 2, 8]), any), was: limits)).uniq
  end

  def test_a_call_in_part_that_is_new_or_made_for_the_first_time_is_no_weakening
    never = whole(units([]), any([]))

    added = changes(orders(search: SEARCH), orders(calls: [in_part], search: SEARCH.with(exhausted: false)))
    assert_equal ["it is new, and some of its inputs are left out"], added.select { |change| change.kind == :shown && change.where == "Orders: place" }.map(&:message)
    assert_equal %i[shown shown compatible], kinds(added)
    # With a call in part before too, the search's own line says nothing new, and this one still names it.
    assert_equal %i[shown compatible], kinds(changes(orders(calls: [in_part], search: SEARCH.with(exhausted: false)),
                                                    orders(calls: [in_part, in_part.with(name: "put")], search: SEARCH.with(exhausted: false))))
    assert_equal %i[compatible], kinds(changes(orders, orders(calls: [whole])))
    found = tried(never, in_part)
    refute_includes kinds(found), :weakening
    assert_match(/the search makes it for the first time, and tries it in part/, on_the_call(found).map(&:message).join)
  end

  # Two cases that the RFC's table doesn't have.
  def test_a_call_that_is_whole_again_is_compatible_and_other_kinds_on_a_whole_call_are_shown
    again = on_the_call(tried(in_part, whole))
    assert_equal [:compatible, "it was tried in part, and every one of its inputs is tried now"], [only(again).kind, only(again).message]

    kinds = only(tried(whole, whole(units, any(%w[Orders::Order Orders::Item]))))
    assert_equal :shown, kinds.kind
  end

  # tickoff (#320): the order of the kinds only decides which inputs are chosen, so it says nothing of a call tried whole.
  def test_another_order_of_the_kinds_is_shown_only_for_a_call_in_part_before_or_after
    turned = any(%w[Orders::Item Orders::Order])
    both = any(%w[Orders::Order Orders::Item])

    assert_empty tried(whole(units, both), whole(units, turned))
    [[in_part(units(given: 2), both), in_part(units(given: 2), turned)], [in_part(units(given: 2), both), whole(units, turned)]].each do |before, after|
      assert_match(/about was given the kinds Orders::Order, Orders::Item, and is now given Orders::Item, Orders::Order/, tried(before, after).map(&:message).join)
    end
    assert_includes kinds(tried(whole(units, both), in_part(units(given: 2), turned))), :weakening
  end

  # storefront (#320): a call that only takes ids of a known kind has nothing that says whether it was made.
  def test_whole_again_is_only_said_of_a_call_that_the_file_shows_was_made
    id = field("order_id", "Pinky::Id", of: "Orders::Order")
    said = only(on_the_call(tried(in_part(id), whole(id))))

    assert_equal :shown, said.kind
    assert_match(/none of its inputs is left out now\. The file doesn't say whether the search still makes it/, said.message)
    assert_match(/the search no longer makes it/, only(on_the_call(tried(in_part, whole(units([]), any([])))).reject { |one| one.message.include?("no longer tries") || one.message.include?("the kinds") }).message)
  end

  # storefront (#320). A flow of Street has a part of Depot, so they are searched together. When their bounds differ, each has
  # a search of its own, and only Depot's file can say that Depot's search left inputs of Street's flow out.
  LINKED = Contract::Linked
  def park(**more) = place(name: "park", to: "flows", **more)
  def arrive(*inputs, in_part: nil) = place(name: "arrive", kind: "flow", in_part:, inputs:, parts: [Contract::Part.new(operation: "Depot::Park", takes: [], refusals: [])], answered: [])
  def row(tried, given: nil, **more) = field("row", min: 0, tried:, given:, **more)

  # Each app: what Depot's search gave the flow when it was in part, the flow in Street's file, and the bounds of each.
  def app(linked, flow, depot: {}, street: {}, exhausted: linked.nil?)
    given = linked && [LINKED.new(module: "Street", name: "arrive", inputs: linked)]
    { "Depot" => orders(name: "Depot", calls: [park], rules: [rule("a row has a number", "searched", on: "Slot")], search: SEARCH.with(inputs: 3, exhausted:, linked_in_part: given, **depot)),
      "Street" => orders(name: "Street", calls: [flow].compact, search: SEARCH.with(exhausted: !flow&.in_part, **street)) }
  end

  def on_the_linked(before, after) = Comparison.of_app(before, after).select { |change| change.where == "Depot: search: Street.arrive" }

  def test_a_linked_call_newly_in_part_is_judged_by_what_this_search_gives_it
    few = arrive(row([0, 1], max: 1))
    many = arrive(row([0, 1, 2, 8, 9], max: 9))
    lost = only(on_the_linked(app(nil, few), app([row([0, 1, 9], given: 5, max: 9)], many)))

    assert_equal :weakening, lost.kind
    assert_match(/\Anone of its inputs was left out, and now some are: row was given 2 values, and is now given 5\. No file says whether this search made the call before, so it counts as one that did\.\z/, lost.message)
    assert_match(/\Aask for less/, lost.next_step)
    assert_equal ["a row has a number"], lost.related.map { |related| related.rule.sentence }

    # Only more steps: the same fields and as many values. No line is a weakening.
    id = field("slot_id", "Pinky::Id", of: "Depot::Slot")
    before = app(nil, arrive(id, row([0, 1], max: 1)))
    after = app([id, row([0, 1], given: 2, max: 1)], arrive(id, row([0, 1], max: 1)), depot: { steps: 6, steps_covered: 6 })
    assert_equal %i[shown], kinds(on_the_linked(before, after))
    refute_includes kinds(Comparison.of_app(before, after)), :weakening
  end

  def test_a_linked_call_that_is_new_or_was_in_part_before
    part = [row([0, 1, 9], given: 5, max: 9)]
    many = arrive(row([0, 1, 2, 8, 9], max: 9))
    assert_equal [[:shown, "it is new, and some of its inputs are left out"]], on_the_linked(app(nil, nil), app(part, many)).map { |one| [one.kind, one.message] }

    assert_empty on_the_linked(app(part, many), app(part, many))
    wider = on_the_linked(app(part, many), app([row([0, 1, 10], given: 6, max: 10)], many))
    assert_includes kinds(wider), :weakening # 9 is allowed, and no longer tried
    assert_match(/its chosen inputs changed: row was given 5 values, and is now given 6/, wider.map(&:message).join)
  end

  # storefront, round 2 of #320. With 25 inputs and none left out, the search can't have made it. With one setting for both
  # modules, the values that are gone say the same.
  def test_a_linked_call_that_is_no_longer_in_part_is_a_weakening_when_it_cannot_have_been_made
    part = [row([0, 1, 9], given: 5, max: 9)]
    many = arrive(row([0, 1, 2, 8, 9], max: 9))
    never = arrive(row([], max: 9))
    # Street's search makes it, or makes it no more either: then the count is that of before.
    [many, never].each do |flow|
      lost = only(on_the_linked(app(part, many), app(nil, flow)))
      assert_equal :weakening, lost.kind
      assert_match(/\Athis search tried it in part, and no longer makes it: /, lost.message)
      assert_match(/\Araise per_kind: or steps: /, lost.next_step)
      assert_equal ["a row has a number"], lost.related.map { |related| related.rule.sentence }
    end

    # Each input may be tried now, and may not: no file says.
    few = only(on_the_linked(app(part, many), app(nil, arrive(row([0, 1], max: 1)))))
    raised = only(on_the_linked(app(part, many), app(nil, many, depot: { inputs: 5 })))
    [few, raised].each { |said| assert_equal [:shown, "this search left some of its inputs out, and now leaves none out. No file says whether it still makes it"], [said.kind, said.message] }

    # A flow that is gone, or that no longer has a part of Depot, is no loss for this module's rules.
    [nil, many.with(parts: [])].each do |flow|
      said = only(on_the_linked(app(part, many), app(nil, flow)))
      assert_equal :shown, said.kind
      assert_match(/it is gone, or no flow links it/, said.message)
    end
  end

  # storefront, round 2 of #320. Street's search never makes the flow, so its file has no kinds. The two modules have the same
  # calls as before, so the kinds are the same too.
  def test_only_more_steps_is_no_weakening_for_a_linked_call_that_its_own_search_never_makes
    id = ->(kinds, **more) { field("about", "Pinky::Id", kinds:, **more) }
    never = arrive(row([], max: 9), id.([]))
    part = [row([0, 9], given: 5, max: 9), id.(%w[Depot::Slot])]
    longer = { depot: { steps: 6, steps_covered: 6 } }
    assert_equal %i[shown], kinds(on_the_linked(app(nil, never), app(part, never, **longer)))
    refute_includes kinds(Comparison.of_app(app(nil, never), app(part, never, **longer))), :weakening

    # With another call that takes ids of a kind, no file says which kinds there were.
    more = app(part, never, **longer)
    more["Street"] = more["Street"].with(calls: [never, place(name: "pave", inputs: [field("road_id", "Pinky::Id", of: "Street::Road")])])
    lost = only(on_the_linked(app(nil, never), more))
    assert_equal :weakening, lost.kind
    assert_match(/the file before doesn't say which kinds about was given/, lost.message)

    # A hidden part that reads another aggregate than before: only the id that it takes shows it, by its name or its `of`.
    reads = lambda do |id_name, of = nil|
      look = Contract::Part.new(operation: "Street::Look", takes: [Contract::Taken.new(name: id_name, from: "Depot::Park", part: 1, answer: "about", of:)], refusals: [])
      arrive(row([], max: 9), id.([])).then { |flow| flow.with(parts: [*flow.parts, look]) }
    end
    assert_equal :weakening, only(on_the_linked(app(nil, reads.("lane_id")), app(part, reads.("road_id"), **longer))).kind
    assert_equal :shown, only(on_the_linked(app(nil, reads.("lane_id")), app(part, reads.("lane_id"), **longer))).kind
    # storefront: an aggregate with the same short name, in a module inside this one.
    lane = reads.("lane_id", "Street::Lane")
    assert_equal :weakening, only(on_the_linked(app(nil, lane), app(part, reads.("lane_id", "Street::Old::Lane"), **longer))).kind
    assert_equal :shown, only(on_the_linked(app(nil, lane), app(part, lane, **longer))).kind
  end

  # storefront, round 2 of #320. No flow linked the modules, so they weren't searched together.
  def test_a_flow_that_links_two_modules_for_the_first_time_is_no_weakening
    before = app(nil, arrive(row([0, 1], max: 1)).with(parts: []))
    said = only(on_the_linked(before, app([row([0, 1, 9], given: 5, max: 9)], arrive(row([0, 1, 2, 8, 9], max: 9)))))

    assert_equal [:shown, "the search makes it for the first time, and tries it in part"], [said.kind, said.message]
  end

  # One search for both modules: the flow's own line says it.
  def test_a_loss_that_both_modules_have_is_said_once
    same = { depot: {}, street: { inputs: 3 } }
    before = app(nil, arrive(row([0, 1], max: 1)), **same)
    after = app([row([0, 1, 9], given: 5, max: 9)], arrive(row([0, 1, 9], given: 5, max: 9), in_part: true), **same)

    assert_equal ["Street: arrive"], Comparison.of_app(before, after).select { |change| change.kind == :weakening }.map(&:where)
  end

  # Street's own search tried other values, so its file doesn't say how many Depot's search gave. Unless nothing that
  # decides it changed, that is a weakening.
  def test_the_values_of_another_search_are_not_taken_for_those_of_this_one
    limits = { street: { values: "field_limits" } }
    before = app(nil, arrive(row([0, 1], max: 1)), **limits)
    wider = on_the_linked(before, app([row([0, 1, 9], given: 5, max: 9)], arrive(row([0, 9], max: 9)), **limits))
    assert_match(/the file before doesn't say how many values row was given/, only(wider).message)
    assert_equal %i[weakening], kinds(wider)

    more = app([row([0, 1], given: 2, max: 1)], arrive(row([0, 1], max: 1)), depot: { steps: 6, steps_covered: 6 }, **limits)
    assert_equal %i[shown], kinds(on_the_linked(before, more))
  end

  def test_a_linked_call_whose_module_has_no_contract_is_a_weakening
    after = app([row([0, 1, 9], given: 5, max: 9)], nil)["Depot"]

    assert_match(/no contract of Street was given/, changes(app(nil, nil)["Depot"], after).find { |change| change.kind == :weakening }&.message.to_s)
  end

  # The file as #298 writes it (format 1), of a search that tried every call whole.
  def test_a_file_of_format_1_says_that_every_call_was_tried_whole
    old = Contract.read(File.read(File.expand_path("support/port.format1.json", __dir__)), "Port")
    assert_equal [1, nil, [nil, nil]], [old.format, old.search.inputs, old.calls.map(&:in_part)]
    both = %w[Port::Boat Port::Crew]
    build, hire = old.calls
    told = hire.with(inputs: [hire.inputs[0].with(kinds: both), hire.inputs[1]])
    now = old.with(format: 2, calls: [build, told], search: old.search.with(inputs: 5))

    assert_equal [[:shown, "Port: search"]], changes(old, now).map { |change| [change.kind, change.where] }
    assert_match(/inputs: is 5, and the file before doesn't say it: every call was tried whole/, only(changes(old, now)).message)

    # Newly in part: the file doesn't say which kinds the plain id had, and that is a weakening. Without a plain id it says all.
    part = ->(call) { call.with(in_part: true, inputs: call.inputs.map { |input| input.tried ? input.with(given: input.tried.size) : input }) }
    search = now.search.with(exhausted: false)
    weaker = changes(old, now.with(calls: [build, part.(told)], search:)).select { |change| change.kind == :weakening }
    assert_match(/the file before doesn't say which kinds for_what was given/, only(weaker).message)
    refute_includes kinds(changes(old, now.with(calls: [part.(build), told], search:))), :weakening
  end

  # A file of the ferry company, with what it lacks: remembered values, an accepted level, and two statuses.
  FERRY = JSON.parse(File.read(File.expand_path("support/crossings.contract.json", __dir__))).tap do |held|
    held["calls"].first["inputs"][1] = { "name" => "passengers", "type" => "Integer", "min" => 1, "max" => 2, "tried" => [1, 2], "not_allowed" => [9, 10] }
    held["calls"].find { |call| call["name"] == "depart" }["guards"][0]["statuses"] = %w[boarding late]
    held["rules"][0].merge!("level" => "searched", "accept" => "searched", "because" => "for now")
    held["constants"] = [{ "name" => "LEAST", "value" => "1" }, { "name" => "MOST", "value" => "9" }]
    # A call in part, with a plain id (RFC 0023).
    held["calls"][0] = held["calls"].first.to_a.insert(3, ["in_part", true]).to_h
    held["calls"].first["inputs"][0] = { "name" => "pass_id", "type" => "Pinky::Id", "kinds" => %w[Crossings::Sailing Passes::Pass] }
    held["calls"].first["inputs"][1]["given"] = 2
    held["search"]["exhausted"] = false
    # A spec, with rows of each status (RFC 0016).
    held["spec"] = { "path" => "spec/Crossings.tla", "files" => [{ "name" => "Crossings.tla", "sha256" => "a" * 64 }, { "name" => "Fares.tla", "sha256" => "b" * 64 }],
                     "rows" => [{ "group" => "action", "name" => "Board", "status" => "done", "level" => "proved" }, { "group" => "action", "name" => "Depart", "status" => "open" },
                                { "group" => "invariant", "name" => "Sailing_1", "status" => "done", "level" => "searched" }],
                     "outside" => %w[Cancel Sailing.captain], "not_compared" => %w[Fare Tide] }
    held["search"]["linked_in_part"] = [{ "module" => "Passes", "name" => "swap", "inputs" => [
      { "name" => "rides", "type" => "Integer", "min" => 1, "max" => 9, "tried" => [1, 2, 9], "given" => 4 },
      { "name" => "about", "type" => "Pinky::Id", "kinds" => %w[Crossings::Sailing Passes::Pass] }
    ] }]
  end

  # Every place in the file: the path to each value, and to each list.
  def places(held, path = [])
    inside = held.is_a?(Hash) ? held.keys : (held.is_a?(Array) ? held.each_index.to_a : [])
    [path, *inside.flat_map { |key| places(held[key], [*path, key]) }]
  end

  # The file with one edit at each place: a value changed, a key or an entry taken out, two entries turned around.
  def edits
    places(FERRY).reject(&:empty?).flat_map do |path|
      *above, key = path
      %i[change remove turn].filter_map do |edit|
        copy = Marshal.load(Marshal.dump(FERRY))
        home = above.reduce(copy) { |held, step| held[step] }
        value = home[key]
        case edit
        when :remove then home.is_a?(Hash) ? home.delete(key) : home.delete_at(key)
        when :turn then value.is_a?(Array) && value.uniq.size > 1 ? value.rotate!(1) : next
        else home[key] = { String => "other", Integer => value.is_a?(Integer) ? value + 1 : 0, TrueClass => false }[value.class] || next
        end
        [[edit, *path].join(" "), copy]
      end
    end
  end

  def read(held)
    Contract.read("#{Contract::Text.__send__(:written, held, "")}\n", "Crossings")
  rescue Contract::Unreadable
    nil
  end

  # No edit that still reads goes unnamed, also beside another one, which alone would hide it.
  def test_every_edit_of_a_file_is_named_alone_and_beside_another
    before = read(FERRY) || flunk("the file itself can't be read")
    beside = Contract::Event.new(name: "Zed", fields: [])
    seen = edits.filter_map do |what, held|
      after = read(held) or next
      refute_equal before, after, what
      refute_empty changes(before, after), what
      refute_empty changes(after, before), "#{what}, undone"
      assert_operator changes(before, after.with(events: [*after.events, beside])).size, :>, 1, what
      what
    end

    assert_operator seen.size, :>, 200
  end

  def test_a_module_that_is_gone_or_new
    whole = { "Orders" => orders(calls: [place], rules: [rule("a")]) }

    assert_equal %i[breaking weakening], kinds(Comparison.of_app(whole, {}))
    assert_equal %i[compatible compatible], kinds(Comparison.of_app({}, whole))
    assert_match(/two modules.*\nNext: /, assert_raises(ArgumentError) { changes(orders, orders(name: "Other")) }.message)
  end
end
