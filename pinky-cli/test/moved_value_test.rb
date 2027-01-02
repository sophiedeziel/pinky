# frozen_string_literal: true

require "minitest/autorun"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

# The `Next:` of a value that comes from somewhere else (RFC 0019, "What `pnk diff` says"), followed in a real app: chirp's
# flows on #322, where following it broke the call further.
class MovedValueTest < Minitest::Test
  ROOT = File.expand_path("../..", __dir__)
  PNK = [RbConfig.ruby, "-I#{ROOT}/pinky-core/lib", "-I#{ROOT}/pinky-cli/lib", "#{ROOT}/pinky-cli/exe/pnk"].freeze
  GENERAL = "make sure that every caller still means the same by this call, or take the value from where it came."
  PRICE = "reads Quote\n    answers :price"
  TAXED = "reads Quote\n    answers taxed: Integer"
  AGAIN = "Lookup, quote_id: :second_id"

  def setup
    @app = File.realpath(Dir.mktmpdir("pnk-moved"))
    write("app.rb", "require \"pinky\"\nPinky.load_app(__dir__)\n")
    write("app/shop.rb", "module Shop\n  extend Pinky::BoundedContext\n  exposes :offer, :checkout\nend\n")
    write("app/shop/events.rb", "module Shop\n  class Offered < Pinky::Event; field :price, Integer; end\n  class Placed < Pinky::Event; field :price, Integer; end\nend\n")
    aggregate("quote", "field :price, Integer\n    def taxed = price\n    evolve { creates(Offered) { |event| new(price: event.price) } }")
    aggregate("order", "field :price, Integer\n    evolve { creates(Placed) { |event| new(price: event.price) } }")
    operation("offer", "creates Quote\n    emits Offered\n    input { field :price, Integer }\n    def decide(input) = [Offered.new(price: input.price)]")
    operation("place", "creates Order\n    emits Placed\n    input { field :price, Integer }\n    def decide(input) = [Placed.new(price: input.price)]")
    operation("lookup", PRICE)
    operation("tax", TAXED)
    git("init", "-q", "-b", "main")
  end

  def teardown = FileUtils.remove_entry(@app)

  def write(file, text)
    FileUtils.mkdir_p(File.dirname("#{@app}/#{file}"))
    File.write("#{@app}/#{file}", text)
  end

  def aggregate(name, body) = write("app/shop/aggregates/#{name}.rb", "module Shop\n  class #{name.capitalize} < Pinky::Aggregate\n    #{body}\n  end\nend\n")
  def operation(name, body) = write("app/shop/operations/#{name}.rb", "module Shop\n  class #{name.capitalize} < Pinky::Operation\n    #{body}\n  end\nend\n")

  def git(*arguments)
    out, status = Open3.capture2e({ "GIT_CONFIG_GLOBAL" => File::NULL, "GIT_CONFIG_SYSTEM" => File::NULL }, "git", "-C", @app, "-c", "user.name=t", "-c", "user.email=t@example.com",
                                  "-c", "maintenance.auto=false", "-c", "gc.auto=0", *arguments)
    assert status.success?, out
    out
  end

  # The flow with these parts, checked.
  def flow(*parts)
    write("app/shop/flows/checkout.rb", "module Shop\n  class Checkout < Pinky::Flow\n#{parts.map { |part| "    part #{part}\n" }.join}  end\nend\n")
    # A missing signature fails nothing, and one that is out of date does.
    FileUtils.rm_rf("#{@app}/sig")
    out, status = Open3.capture2e(*PNK, "check", chdir: @app)
    assert status.success?, out
  end

  def commit(*parts)
    flow(*parts)
    git("add", "-A")
    git("commit", "-q", "-m", "before")
  end

  # What is said of the price that Place takes, or nil when it comes from where it did, and the exit code.
  def moved
    out, status = Open3.capture2e(*PNK, "diff", "main", chdir: @app)
    # The flow answers the price too, and two changes in a row with one next step say it once.
    said = out[/takes price from .*\n(?:breaking  .*\n)*  Next: (.*)$/, 1]
    assert_equal out.include?("takes price from"), !said.nil?, out
    [said, status.exitstatus]
  end

  # Not of a moved value: what to do about contracts of BASE that can't be read. With the file still there, the check stopped at
  # it too. And with a submodule in the place of the folder, removing the folder alone left nothing to commit (#378).
  def test_a_base_with_contracts_that_cannot_be_read_can_be_checked_again
    commit("Lookup", "Place")
    file = "#{@app}/contracts/shop.json"
    whole = File.read(file)
    good = git("rev-parse", "HEAD").strip
    submodule = -> { git("rm", "-r", "-q", "--cached", "contracts") && git("update-index", "--add", "--cacheinfo", "160000,#{good},contracts") }
    format = -> { File.write(file, whole.sub(/"format": \d+/, '"format": 99')) && git("add", "contracts") }
    { "submodule" => submodule, "format" => format }.each do |name, breaks|
      git("checkout", "-q", "-f", "-b", name, good)
      breaks.call
      git("commit", "-q", "-m", name)
      FileUtils.mkdir_p(File.dirname(file))
      File.write(file, whole)
      out, status = Open3.capture2e(*PNK, "diff", name, chdir: @app)
      assert_equal 2, status.exitstatus, out
      remove, add, save = out.match(/There, run git (rm .*?), then pnk check with this version of Pinky, then git (add .*?) and git (commit)\. Give pnk diff that branch\.$/)&.captures
      refute_nil save, out

      FileUtils.rm_rf("#{@app}/contracts")
      git("checkout", "-q", "-f", "-b", "#{name}-checked", name)
      git(*remove.split)
      flow("Lookup", "Place")
      git(*add.split)
      git(save, "-q", "-m", "checked")
      out, status = Open3.capture2e(*PNK, "diff", "#{name}-checked", chdir: @app)
      assert_equal 0, status.exitstatus, out
    end
  end

  def test_an_answer_that_hides_another_gets_another_name
    commit("Lookup", "Tax", "Place")
    operation("tax", "#{PRICE}, taxed: Integer")
    flow("Lookup", "Tax", "Place")
    assert_equal ["if Shop::Lookup still answers price, to keep what Shop::Lookup answers as price, rename price of Shop::Tax in the flow: part Tax, price: :another_name. " \
                  "If not, answer it there again first. Then run pnk check and pnk diff again. If the two are always equal, say so in the pull request.", 1], moved

    flow("Lookup", "Tax, price: :another_name", "Place")
    assert_equal [nil, 0], moved
  end

  # No contract has what an operation answers and its flow doesn't use, so the sentence starts with "if".
  def test_an_answer_that_is_gone_from_its_operation
    commit("Lookup", "Tax", "Place")
    operation("tax", "#{PRICE}, taxed: Integer")
    operation("lookup", TAXED)
    flow("Lookup", "Tax", "Place")

    assert_match(/\Aif Shop::Lookup still answers price, .* If not, answer it there again first\./, moved.first)

    operation("lookup", PRICE)
    flow("Lookup", "Tax, price: :another_name", "Place")
    assert_equal [nil, 0], moved
  end

  # The one that was there is the second now, so another name for the second would take the price from the new one.
  def test_a_part_that_is_added_before_another_of_its_operation_names_no_line
    commit("Lookup", "Place")
    flow(AGAIN, "Lookup", "Place")
    assert_equal [GENERAL, 1], moved

    # Nor do two that change places.
    commit("Lookup", AGAIN, "Tax", "Place")
    operation("tax", "#{PRICE}, taxed: Integer")
    flow(AGAIN, "Lookup", "Tax", "Place")
    assert_equal [GENERAL, 1], moved
  end

  def test_an_answer_that_got_another_name_is_not_hidden
    commit("Lookup", "Tax", "Place")
    operation("tax", "#{PRICE}, taxed: Integer")
    flow("Lookup, price: :old_price", "Tax", "Place")
    assert_equal [GENERAL, 1], moved

    # Taking it from where it came.
    flow("Lookup", "Tax, price: :another_name", "Place")
    assert_equal [nil, 0], moved
  end

  def test_the_second_of_two_parts_that_got_another_name_is_not_hidden
    commit("Lookup", AGAIN, "Place")
    flow("Lookup", "#{AGAIN}, price: :other", "Place")

    assert_equal [GENERAL, 1], moved

    flow("Lookup", AGAIN, "Place")
    assert_equal [nil, 0], moved
  end

  # chirp, on #322: Place takes the new answer by its own name, so another name for it wouldn't bring the caller's back.
  def test_a_value_of_the_caller_that_no_answer_of_its_name_hides
    commit("Tax", "Place")
    operation("tax", "#{PRICE}, taxed: Integer")
    flow("Tax, price: :tax_price", "Place, price: :tax_price")
    assert_equal [GENERAL, 1], moved

    # The control: hidden by an answer of the same name.
    flow("Tax", "Place")
    assert_match(/\Ato keep the caller's price, rename price of Shop::Tax in the flow: /, moved.first)
    flow("Tax, price: :another_name", "Place")
    assert_equal [nil, 0], moved
  end

  # chirp, on #322: one rename shows the next part that hides it.
  def test_of_three_parts_it_says_to_look_again
    commit("Lookup", "Place")
    third = "Lookup, quote_id: :third_id"
    flow("Lookup", AGAIN, third, "Place")
    assert_match(/, at its part 3: .* Then run pnk check and pnk diff again\./, moved.first)

    flow("Lookup", AGAIN, "#{third}, price: :third_price", "Place")
    assert_match(/, at its part 2: /, moved.first)

    flow("Lookup", "#{AGAIN}, price: :second_price", "#{third}, price: :third_price", "Place")
    assert_nil moved.first
  end

  def test_of_two_parts_of_one_operation_it_says_which
    commit("Lookup", "Place")
    flow("Lookup", AGAIN, "Place")
    assert_match(/ rename price of Shop::Lookup in the flow, at its part 2: part Lookup, price: :another_name\./, moved.first)

    flow("Lookup", "#{AGAIN}, price: :another_name", "Place")
    assert_nil moved.first
  end
end
