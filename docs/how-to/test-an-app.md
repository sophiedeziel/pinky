# Test an app

This page writes tests for an app, with an empty store for each one. The examples use Minitest and the app that
[`pnk new`](../reference/pnk.md#pnk-new-name) creates. They work the same way in another test library.

**What to test:** [`pnk check`](../reference/pnk.md#pnk-check-module) looks for calls that break your rules. It can't tell
whether you wrote the rule that you meant, or whether a call answers what you expect. Tests can.

## 1. Load the app, and call its modules

A test calls a module as any other code does. Put this in `test/issue_test.rb`:

```ruby
require "minitest/autorun"
require_relative "../app"

class IssueTest < Minitest::Test
  def test_a_new_pass_has_its_rides
    Pinky.from_empty do
      pass = Passes.issue(rides: 10).value[:pass_id]

      assert_equal 10, Passes.show_pass(pass_id: pass).value[:rides_left]
    end
  end
end
```

`Pinky.from_empty` runs the block on an empty store, and forgets it at the end. Without it, every test of the process
shares one store, and sees what the others left there.

Run the tests:

```sh
bundle exec rake test
```

## 2. Give every test an empty store

To avoid writing the block in each test, wrap Minitest's `run`. `setup`, the test and `teardown` then all run
inside the block. Put this in
`test/use_rides_test.rb`:

```ruby
require "minitest/autorun"
require_relative "../app"

class UseRidesTest < Minitest::Test
  def run = Pinky.from_empty { super }

  def setup
    @pass = Passes.issue(rides: 2).value[:pass_id]
  end

  def test_rides_are_used
    assert_predicate Passes.use_rides(pass_id: @pass, rides: 2), :ok?
    assert_equal 0, rides_left
  end

  def test_a_pass_without_enough_rides_is_refused
    answer = Passes.use_rides(pass_id: @pass, rides: 3)

    refute_predicate answer, :ok?
    assert_equal :not_enough_rides, answer.refusal.code
    assert_equal 2, rides_left
  end

  private

  def rides_left = Passes.show_pass(pass_id: @pass).value[:rides_left]
end
```

- **Compare the refusal's `code`, and not its `message`.** The wording of messages may change in any release of Pinky.
- **Check that a refused call changed nothing,** as the last line of the second test does.
- **An operation exposed to flows only** can't be called alone. Test it through a flow that uses it.

The block's store is seen by the threads that the block starts, and by no other. So tests can run at the same time.

## 3. Compare a listing's rows without their order

The order of a listing's rows isn't promised. A test that relies on it can fail after an upgrade. Sort the rows, or compare
them as a set.

This listing goes in `app/passes/listings/passes_with_rides.rb`:

```ruby
module Passes
  class PassesWithRides < Pinky::Listing
    reads Pass
    input { field :rides, Integer, min: 1 }
    where { |pass, input| pass.rides_left >= input.rides }
    answers :rides_left
  end
end
```

Expose it in `app/passes.rb`:

```ruby
exposes :issue, :use_rides, :show_pass, :passes_with_rides
```

Then test it, in `test/passes_with_rides_test.rb`:

```ruby
require "minitest/autorun"
require_relative "../app"

class PassesWithRidesTest < Minitest::Test
  def run = Pinky.from_empty { super }

  def test_only_passes_with_enough_rides_are_listed
    [8, 2, 5].each { |rides| Passes.issue(rides:) }

    rows = Passes.passes_with_rides(rides: 4).value

    assert_equal [5, 8], rows.map { |row| row[:rides_left] }.sort
  end
end
```

`pnk check` never runs a listing, so a test is the only thing that tries its `where` before a user does.

## When a test fails in an unexpected way

| What you see | Why | What to do |
|---|---|---|
| `undefined method '[]' for nil` | A call was refused, so its `value` is `nil`. Often it is one that prepares the test. | Print the answer: it says why. |
| A call refused with `:not_found`, for an id that exists. Printed, the answer says `this pass_id comes from another store`. | The id was made outside the block, or in another one. | Make it inside the same `Pinky.from_empty` block. |
| A count or a listing has more than the test made | The test isn't in a `Pinky.from_empty` block, so it shares one store with others. | Wrap it, or wrap `run`, as in [step 2](#2-give-every-test-an-empty-store). |
| `Pinky::Violation` | The call broke a rule, or the app's code built something impossible. It is a bug in the app. | Follow the message's `Next:` line. |

## Read more

- [Call an app from other code](call-an-app.md): answers, refusals and errors
- [Every operation is a contract](../explanation/every-operation-is-a-contract.md): what the search and the proof find
- [RFC 0008](../../rfc/0008-public-surface.md): what a test may rely on
