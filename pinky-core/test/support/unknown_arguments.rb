# frozen_string_literal: true

require "pp" # adds methods to every object, which are asked too
require "pinky/internal/prover"

# What Ruby's own objects do with an unknown value, in whatever way they are given it. Found `(x..100).size`, which gave
# nil without asking.
#
# In two files, so that they run at the same time: UnknownArgumentTest and UnknownArgumentInACollectionTest.
module UnknownArguments
  include Pinky::Internal::Prover

  FORMS = [->(r, m, x) { r.public_send(m, x) }, ->(r, m, x) { r.public_send(m, [x]) }, ->(r, m, x) { calls = 0; r.public_send(m) { (calls += 1) > 9 ? raise("enough") : x } }].freeze
  # They end or block the test, or give something else each time.
  IMPURE = %i[
    step cycle instance_eval instance_exec class_eval class_exec module_eval module_exec define_method alias_method
    undef_method remove_method attr attr_accessor attr_reader attr_writer include prepend extend const_missing
    shuffle shuffle! sample sum object_id __id__ hash inspect to_s methods display pp define_singleton_method
    public_class_method private_class_method public_constant private_constant deprecate_constant public_instance_method
    instance_method remove_class_variable class_variable_set const_set autoload set_temporary_name to_enum enum_for
    public_send send __send__ refinements pretty_inspect pretty_print_cycle infect_an_assertion reset
  ].freeze

  # `least` is how many answers must be compared, so that the test can't pass by comparing nothing.
  def assert_never_a_wrong_answer(receivers, least:, ranges: [])
    verbose = $VERBOSE
    $VERBOSE = nil # Ruby warns about each method that ignores the block.
    compared = 0
    calls = receivers.flat_map do |receiver|
      names = (receiver.public_methods - IMPURE).reject { |name| name.end_with?("=") && name.match?(/\w/) }
      names.product(FORMS).map { |name, form| [receiver, name, form] }
    end
    calls += %i[size to_a sum min max count minmax].product(ranges).map { |name, form| [nil, name, form] }
    calls.each do |receiver, name, form|
      play = ->(x) { form.call(receiver.is_a?(Module) ? receiver : receiver.dup, name, x) }
      paths = Exploration.paths(:a, max_paths: 40, max_questions: 10, &play)
      [-1, 7].each do |value|
        paths.select { |path| path.conditions.all? { |condition| worked_out(condition, value) } }.each do |path|
          next if path.outcome.is_a?(NoTranslation)

          compared += 1
          assert_equal [plainly { play.call(value) }], [answer(path.outcome, value)],
                       "#{receiver.inspect}.#{name}, form #{FORMS.index(form)}, with #{value}"
        end
      end
    end
    assert_operator compared, :>, least
  ensure
    $VERBOSE = verbose
  end

  private

  def plainly
    simple(yield)
  rescue StandardError => e
    e.class
  end

  def answer(outcome, value) = outcome.is_a?(Raised) ? outcome.error.class : simple(outcome.value, value)

  # A result to compare: an unknown integer worked out for `value`, and anything that has no value of its own by its class.
  def simple(result, value = nil)
    case result
    when SymbolicInteger then worked_out(StandIn.instance_method(:pinky_term).bind_call(result), value)
    when Integer, Float, Rational, Complex, String, Symbol, true, false, nil then result
    when Array, Set then result.to_a.map { |item| simple(item, value) }
    when Hash then result.to_a.map { |pair| simple(pair, value) }
    when Range then [simple(result.begin, value), simple(result.end, value)]
    else result.class
    end
  end

  def worked_out(term, value)
    case term
    in Term::Unknown then value
    in Term::Constant(value: known) then known
    in Term::Application(function:, arguments:)
      left, right = arguments.map { |argument| worked_out(argument, value) }
      case function
      when :div then left.div(right)
      when :mod then left % right
      when :"=" then left == right
      when :not then !left
      else right ? left.public_send(function, right) : -left
      end
    end
  end
end
