# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/comparing"

# The same evaluator with the prover's unknowns. Each definition of Values.tla has to come to what it comes to with the real
# values, on the path that these take. Then whole actions are compared with operations.
class EvaluatorWithUnknownsTest < Minitest::Test
  include Comparing

  # What isn't followed, and why. An unknown number is no key of a hash, so it is no key of a function, and a set that has one in it
  # isn't gone over. Each of them is followed for the values without one, and in what comes before.
  KEY = "Integer#hash can't be translated for an unknown value"
  STOPPED = %w[Within Same Pairs InSubsets Every Some Function Total Counted Maps].freeze

  # The definitions that the calls shared with EvaluatorAgainstTLCTest leave out, and what has no value.
  def more
    [["Bare", ""], ["Bare", " \t"], ["Bare", "\u00A0"], ["Bare", "a "], ["Total", set(2, 3)], ["TotalOf", map(1 => 2, 2 => 5)], ["Counted", set(4, 5)],
     *[0, -2, 3].flat_map { |b| [["Div", 5, b], ["Mod", 5, b]] }, ["NoOther", 3], ["Less", "a", 1], ["Same", 1, "a"], ["InNat", "a"], ["Followed", 1], ["Compared", 1], ["Deep", 1], ["Maps", 1, 2], ["EachTrue", set(true)], ["Misspelled", record(aboard: 1), 2], ["Quotients", set]]
  end

  # The value with an unknown for each number and text in it. The keys of a function stay as they are.
  def unknown(value, names, taken)
    case value
    when Integer then names << :"n#{names.size}" and taken.shift
    when String then names.push(:"n#{names.size}", :"n#{names.size + 1}") and Prover::SymbolicText.new(taken.shift, taken.shift)
    when Values::Group then Values::Group.of(value.list.map { |one| unknown(one, names, taken) })
    when Values::Function then map(value.pairs.transform_values { |one| unknown(one, names, taken) })
    else value
    end
  end

  def numbers(value)
    case value
    when Integer then [value]
    when String then [value.length, Prover::SymbolicText.number(value)]
    when Values::Group then value.list.flat_map { |one| numbers(one) }
    when Values::Function then value.pairs.values.flat_map { |one| numbers(one) }
    else []
    end
  end

  # What it is made of, without the numbers and the texts.
  def shape(value)
    case value
    when Integer, String then value.class
    when Values::Group then [:set, value.list.map { |one| shape(one) }]
    when Values::Function then value.pairs.transform_values { |one| shape(one) }
    else value
    end
  end

  # A value without a set in it. A set can't be asked for its members once the walk is over, so it is asked for some here.
  def asked(value, of)
    return value unless value.is_a?(Values::Group)

    of.map { |one| value.has?(one) }
  end

  def real(value, values)
    case value
    when Prover::SymbolicInteger then holds(Object.instance_method(:instance_variable_get).bind_call(value, :@term), values)
    when Prover::SymbolicText then Prover::SymbolicText.numbered(holds(Object.instance_method(:instance_variable_get).bind_call(value, :@characters).then { |characters| Object.instance_method(:instance_variable_get).bind_call(characters, :@term) }, values))
    when Values::Function then value.pairs.transform_values { |one| real(one, values) }
    when Array then value.map { |one| real(one, values) }
    else value
    end
  end

  def holds(term, values)
    return values.fetch(term.name) if term.is_a?(Prover::Term::Unknown)
    return term.value if term.is_a?(Prover::Term::Constant)

    one, *rest = term.arguments.map { |argument| holds(argument, values) }
    case term.function
    when :not then !one
    when :and then [one, *rest].all?
    when :or then [one, *rest].any?
    when :abs then one.abs
    when :- then rest.empty? ? -one : one - rest.fetch(0)
    when :div then one / rest.fetch(0)
    when :mod then one % rest.fetch(0)
    else one.public_send(term.function == :"=" ? :== : term.function, rest.fetch(0))
    end
  end

  # Two values to ask a set for: some of its own, or numbers.
  def members(value) = value.is_a?(Values::Group) ? (value.known.to_a + [1, 2]).then { |all| all.first.is_a?(Integer) ? [1, 2] : all.first(2) } : []

  def outcome
    [:value, yield]
  rescue Evaluator::Unevaluated => e
    [:none, e.message, e.unit, e.line]
  rescue Values::Unclear => e
    [:unclear, e.message]
  end

  def test_each_definition_comes_to_the_same_as_with_the_real_values
    stopped = Hash.new { |all, name| all[name] = [] }
    followed = Hash.new(0)
    few = (calls + more).uniq.select { |_, *given| given.sum { |one| numbers(one).size } <= 4 } # Each question of a set of unknowns doubles the paths.
    few.group_by { |name, *given| [name, given.map { |one| shape(one) }] }.each_value do |alike|
      alike.group_by { |name, *given| outcome { members(evaluate(name, *given)) } }.each do |(_, of), same|
        name, *example = same.first
        evaluator = Followed.new(Evaluating.spec, constants: { "One" => ONE, "Two" => TWO })
        definition = Evaluating.spec.root.definitions.find { |one| one.name == name }
        names = example.flat_map { |one| numbers(one) }.each_index.map { |at| :"n#{at}" }
        paths = evaluator.paths(*names, max_paths: 2_000) do |*integers|
          given = definition.parameters.zip(example.map { |one| unknown(one, [], integers) }).to_h
          outcome { asked(evaluator.evaluate(definition.body, given:), of || []) }
        end
        same.each do |_, *given|
          values = names.zip(given.flat_map { |one| numbers(one) }).to_h
          taken = paths.select { |path| path.conditions.all? { |condition| holds(condition, values) } }
          assert_equal 1, taken.size, [name, given].inspect
          got = taken.first.outcome
          if got.is_a?(Prover::NoTranslation)
            next stopped[name] |= ["#{got.reason}, at #{got.location}"]
          end
          assert_kind_of Prover::Returned, got, [name, given].inspect
          assert_equal outcome { real(asked(evaluate(name, *given), of || []), {}) }, real(got.value, values), [name, given].inspect
          followed[name] += 1
        end
      end
    end

    assert_equal STOPPED.to_h { |name| [name, ["#{KEY}, at Values.tla:#{line(name)}"]] }, stopped
    assert_operator followed.values.sum, :>, 900
    # Neither with real values nor here: a state, a whole run, or another spec's. The actions come below.
    left = Evaluating.spec.root.definitions.reject { |one| followed.key?(one.name) || stopped.key?(one.name) || one.name.match?(/\A(?:Board|Rename|Sail)/) }.map(&:name)
    assert_equal %w[Endless Step vars Kept KeptPass Level Always Ends Leads Often Settles Weak Strong Theirs UsesUnknown Name_after quiet Most_people Afloat_moved Heavy Any_name Asked listed named given op KeptByLet KeptByLetAlone KeptByName], left
  end

  def line(name) = Evaluating.spec.root.definitions.find { |one| one.name == name }.body.line
  def operation(name) = Boats.const_get(name)

  def assert_different(words, name, operation: name[/\A[A-Z][a-z]+/])
    found = compare(operation(operation), action(name))

    refute_predicate found, :proved?, name
    assert_empty found.open, name
    assert_equal [words], found.different.map(&:first).uniq, name
    found.different.map(&:last)
  end

  # `words` for the lines of `found` that say why nobody knows.
  def assert_open(words, found)
    refute_predicate found, :proved?
    assert_empty found.different
    refute_empty found.open
    found.open.each { |line| assert_match(words, line) }
  end

  def test_an_action_that_does_what_the_operation_does_is_proved
    { "Board" => %w[invalid_input not_found not_boarding full], "Rename" => %w[not_found blank same_name], "Sail" => %w[invalid_input blank] }.each do |name, refused|
      found = compare(operation(name), action(name))

      assert_empty found.different + found.open, name
      assert_equal [:accepted, *(:another_kind unless name == "Sail"), *refused].map(&:to_s).sort, found.answers.map(&:to_s).uniq.sort, name
      assert_predicate found, :proved?, name
    end
  end

  # 21 is refused by both, with another code, and only because the input isn't kept within the code's own limits.
  def test_a_limit_that_is_one_off_is_found
    words = "the code refuses with invalid_input, and the spec with full"
    found = compare(operation("Board"), action("Board_one_more"))

    assert_equal [21], found.different.map { |_, model| model[:"input people"] }.uniq
    assert_equal [words, "the code refuses with invalid_input, and the spec with nothing", "the code refuses with invalid_input, and the spec with not_boarding",
                  "the code refuses with invalid_input, and the spec with not_found"].sort, found.different.map(&:first).uniq.sort
    assert_different "the code refuses with not_boarding, and the spec with full", "Board_full_first"
  end

  def test_what_is_wrong_for_one_number_is_found_also_where_no_run_gets
    after = "the state after isn't the spec's"

    assert_equal([10], assert_different(after, "Board_wrong_at_ten").map { |model| model[:"input people"] })
    assert_equal([777], assert_different(after, "Board_wrong_where_no_run_gets").map { |model| model[:"state capacity"] })
    assert_different after, "Sail_with_one"
    refute_empty compare(operation("Rename"), action("Rename_to_blank")).different
    # Its twin is wrong only where a rule of the module is broken.
    assert_predicate compare(operation("Board"), action("Board_wrong_against_a_rule")), :proved?
  end

  def test_the_other_records_and_the_other_variables_are_compared
    ["Board_another_too", "Board_and_a_pass"].each { |name| assert_different "the state after isn't the spec's", name }
    assert_different "the spec leaves sailing free", "Board_without_a_word_on_the_boats"
    others = compare(operation("Board"), action("Board_and_no_word_of_the_others"))
    # When the call is about Two, it says that this boat changes and that it stays the same.
    assert_equal ["the spec leaves sailing free", "the state after isn't the spec's"], others.different.map(&:first).uniq.sort
    assert_different "the spec leaves pass free", "Board_and_no_word_of_the_pass"
  end

  # The boat of the call can be one that the spec names (storefront's, on #327).
  def test_what_is_wrong_only_for_a_boat_that_the_spec_names_is_found
    after = "the state after isn't the spec's"
    %w[Board_wrong_for_one Board_wrong_for_two Sail_wrong_for_two].each { |name| assert_different after, name }
    assert_different "the spec leaves pass free", "Board_and_the_pass_but_for_named"
    refute_predicate compare(operation("Board"), action("Board_not_two")), :proved?
    assert_predicate compare(operation("Board"), action("Board_right_for_two")), :proved?
  end

  # One field of a boat that the spec knows (storefront's, on #327).
  def test_a_field_that_is_left_free_is_found
    { "Board_any_name_by_a_let" => "its].name", "Sail_any_captain" => "its].captain", "Sail_any_status" => "its].status", "Sail_at_least" => "its].aboard", "Sail_at_most" => "its].aboard", "Board_any_capacity_beside" => "another].capacity", "Board_any_captain_beside" => "another].captain" }.each do |name, field|
      assert_includes compare(operation(name[/\A[A-Z][a-z]+/]), action(name)).different.map(&:first), "the spec leaves sailing[#{field} free", name
    end
    # What the form of the action gives one value isn't asked again, and the result says which variables these are.
    { "Board" => %w[pass sailing], "Board_over" => %w[pass sailing], "Board_any_name" => %w[pass], "Board_any_name_by_another_name" => %w[pass], "Sail_or_one_more" => %w[pass],
      "Board_and_the_pass_or_three" => %w[sailing], "Board_and_no_word_of_the_others" => %w[pass] }.each { |name, fixed| assert_equal fixed, fixed(action(name).body), name }
    assert_equal %w[pass sailing], compare(operation("Board"), action("Board")).fixed
    # RFC 0016 asks that the state after is one that the spec allows, and this one allows it.
    assert_predicate compare(operation("Sail"), action("Sail_or_one_more")), :proved?
  end

  # tickoff's, on #327: the helper took a name of FormsPasses, which Values doesn't see, for the one of Values.
  def test_a_name_means_what_it_does_in_its_own_module
    assert_different "the spec leaves pass free", "Board_quiet"
    # The same with a name that Values does see, and with those of a parameter and a LET of another module.
    %w[Board_quiet_there Board_rises_there].each do |name|
      assert_predicate compare(operation("Board"), action(name)).tap { |found| assert_equal %w[pass sailing], found.fixed, name }, :proved?, name
    end
    # These read the state after, so another name is tried for the boat: the test above does it for the first.
    assert_equal [%w[sailing], %w[pass], %w[pass]], %w[Board_quiet Board_any_name_by_a_let Board_any_name_by_a_parameter].map { |name| fixed(action(name).body) }
  end

  # tickoff's, on #327: the boat on the left of @@ comes first.
  def test_a_boat_that_is_put_before_the_store
    assert_predicate compare(operation("Board"), action("Board_over")), :proved?
    assert_different "the state after isn't the spec's", "Board_over_another_too"
  end

  # Whichever side comes first, the pass is free when it has three rides, and only then.
  def test_a_variable_that_is_free_for_one_value_is_found_whatever_the_order
    %w[Board_and_the_pass_or_three Board_and_three_or_the_pass Board_and_the_pass_if_not_three].each do |name|
      assert_equal [3], assert_different("the spec leaves pass free", name).map { |model| model[:beside] }.uniq, name
    end
    assert_predicate compare(operation("Board"), action("Board_and_the_pass")), :proved?
    # Nobody knows whether it is free when that depends on a record that nobody knows.
    %w[Board_and_the_pass_or_one_unknown Board_and_one_unknown_or_the_pass].each do |name|
      assert_open(/\Astopped: it asks for whether a store has a record that nothing is known about, at Values\.tla:#{line(name)}\z/, compare(operation("Board"), action(name)))
    end
  end

  # Each of them is what only the search can compare.
  def test_what_depends_on_records_that_nobody_knows_stops_with_its_line
    assert_open(/\Astopped: it asks for every id of a store, at Values\.tla:#{line("Board_every")}\z/, compare(operation("Board"), action("Board_every")))
    # It is wrong when the call is about One, and otherwise nobody knows.
    found = compare(operation("Board"), action("Board_one_that_may_be_there"))
    assert_equal ["the state after isn't the spec's"], found.different.map(&:first).uniq
    assert_equal ["stopped: it asks for whether a store has a record that nothing is known about, at Values.tla:#{line("Board_one_that_may_be_there")}"], found.open.uniq
    assert_open(/\Ano value: a store that has nothing for an id, at Values\.tla:\d+\z/, compare(operation("Board"), action("Board_never_missing")))
  end

  def test_no_path_no_time_and_no_accepted_call_are_no_proof
    assert_open(/\Astopped: it has more than 3 paths, at .+comparing\.rb:\d+\z/, compare(operation("Board"), action("Board"), paths: 3))
    assert_open(/\AThe solver can't settle the question/, compare(operation("Board"), action("Board"), max_work: 1))
    found = Compared.new(answers: %w[full], conditions: %w[full], different: [], open: [], fixed: [])

    refute_predicate found, :proved?
    assert_predicate found.with(answers: [:accepted, "full"]), :proved?
    refute_predicate found.with(answers: [:accepted]), :proved?
    # It isn't the action's own condition that refuses an id of another kind.
    refute_predicate found.with(answers: %i[accepted another_kind], conditions: %w[invalid_input]), :proved?
  end

  # A set that is returned is asked later, and what goes wrong then has no line.
  def test_a_set_that_is_asked_in_the_walk_can_have_no_value
    evaluator = Followed.new(Evaluating.spec)
    union = Evaluating.spec.root.definitions.find { |one| one.name == "Union" }.body
    paths = evaluator.paths(:n) { |n| evaluator.evaluate(union, given: { "s" => set(n), "t" => Values::Group::TEXTS }).has?(1) }

    assert_equal [Values::Unclear], paths.map { |path| path.outcome.error.class }.uniq
  end

  # Two paths that stop at two lines, and one that stops in the test's own code after them.
  def test_each_path_has_its_own_line
    evaluator = Followed.new(Evaluating.spec)
    bodies = %w[Maps Counted].map { |name| Evaluating.spec.root.definitions.find { |one| one.name == name }.body }
    paths = evaluator.paths(:n) do |n|
      next evaluator.evaluate(bodies.first, given: { "a" => n, "b" => 1 }) if n > 5
      next evaluator.evaluate(bodies.last, given: { "s" => set(n, 1) }) if n > 3

      { n => 1 }
    end

    assert_equal ["Values.tla:#{line("Maps")}", "Values.tla:#{line("Counted")}", "#{File.basename(__FILE__)}:#{__LINE__ - 3}"], paths.map { |path| File.basename(path.outcome.location) }
  end

  # The spec is only where the walk ends, since the code went on after what stopped it.
  def test_code_that_goes_on_after_it_stopped_keeps_its_own_place
    evaluator = Followed.new(Evaluating.spec)
    less = Evaluating.spec.root.definitions.find { |one| one.name == "Less" }.body
    paths = evaluator.paths(:n) do |n|
      begin
        { n => 1 }
      rescue Exception
        nil
      end
      evaluator.evaluate(less, given: { "a" => n, "b" => 1 })
    end

    assert_equal ["#{File.basename(__FILE__)}:#{__LINE__ - 7}"], paths.map { |path| File.basename(path.outcome.location) }
  end

  def test_what_the_apps_code_stops_keeps_its_own_place
    paths = Followed.new(Evaluating.spec).paths(:n) { |n| { n => 1 } }

    assert_equal ["#{File.expand_path(__FILE__)}:#{__LINE__ - 2}"], paths.map { |path| File.expand_path(path.outcome.location) }
  end
end
