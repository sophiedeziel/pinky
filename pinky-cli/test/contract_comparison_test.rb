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
  SEARCH = Contract::Search.new(steps: 5, per_kind: 2, states: 200_000, values: "field_limits_and_samples", exhausted: true, steps_covered: 5)

  def place(**more) = Contract::Call.new(**PLACE, **more)

  def orders(calls: [], rules: [], search: SEARCH, constants: [], aggregates: [], events: [], name: "Orders")
    Contract.new(format: 1, module: name, calls:, rules:, search:, constants:, aggregates:, events:)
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

  def test_a_part_that_starts_or_stops_taking_a_value_is_not_judged
    takes = checkout(%w[rate], [], CALLER)
    ignores = takes.with(parts: [takes.parts.first, takes.parts.last.with(takes: [])])

    assert_equal %i[not_judged], kinds(between(takes, ignores))
    assert_equal %i[not_judged], kinds(between(ignores, takes))
  end

  # The sources of a flow's values have nothing to be compared with.
  def test_an_operation_that_becomes_a_flow_is_not_judged_and_a_listing_that_becomes_one_breaks
    flow = place(kind: "flow", parts: [])

    assert_equal %i[not_judged], kinds(between(place, flow))
    assert_equal %i[not_judged], kinds(between(flow, place))
    assert_equal %i[breaking], kinds(between(place(kind: "listing"), flow))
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
                 "If the two are always equal, say so in the pull request.", said[caller, moved]
    taking = moved.with(parts: [moved.parts[0].with(takes: [Contract::Taken.new(name: "rate", from: "caller", input: "rate")]), moved.parts[1]])
    assert_equal "to keep the caller's rate, rename rate of Quotes::Lookup in its answers. One that emits has it from its event, " \
                 "and one that reads from its aggregate, where a method can give it another name. If the two are always equal, say so in the pull request.", said[caller, taking]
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

    assert_match(/\Aif Quotes::Lookup still answers rate, to keep what Quotes::Lookup answers as rate, rename rate of Quotes::Tax in the flow: part Quotes::Tax, rate: :another_name\. If not, answer it there again first\. If the two/, said[[lookup], [lookup, tax]])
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

  # A file of the ferry company, with what it lacks: remembered values, an accepted level, and two statuses.
  FERRY = JSON.parse(File.read(File.expand_path("support/crossings.contract.json", __dir__))).tap do |held|
    held["calls"].first["inputs"][1] = { "name" => "passengers", "type" => "Integer", "min" => 1, "max" => 2, "tried" => [1, 2], "not_allowed" => [9, 10] }
    held["calls"].find { |call| call["name"] == "depart" }["guards"][0]["statuses"] = %w[boarding late]
    held["rules"][0].merge!("level" => "searched", "accept" => "searched", "because" => "for now")
    held["constants"] = [{ "name" => "LEAST", "value" => "1" }, { "name" => "MOST", "value" => "9" }]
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
