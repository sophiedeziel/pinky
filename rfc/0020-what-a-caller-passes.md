# RFC 0020: A module says what a caller passes

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#211
- **Amends:** RFC 0008 (one more entry in the list of what is public)
- **History:** draft 2026-12-29 · discussion 2026-12-29 (revised after the first round of reviews, 2026-12-29) ·
  accepted 2026-12-29 (merged as PR #211) ·
  amended 2026-12-29 by RFC 0025 (a key `renamed_from`)

## Summary

`Crossings.inputs(:depart)` answers what a caller passes to `Crossings.depart`: each input's name, its type and its
limits, ids included. It works for every call that a module exposes to everyone, and raises for any other name.

## Motivation

A to-do app keeps sketches of its screens, and a test checks that every call in a sketch exists and takes exactly the
inputs that the sketch names (#6). `Tasks.exposes` answers the first half. Nothing public answers the second, so the test
calls a private method of the module, and that breaks with any change inside Pinky.

It also has to know a rule by heart: `input.fields` leaves out the id of the aggregate that an operation changes or
reads, and the caller still passes it. A form, API documentation and an agent's list of tools need the same answer.

## Design

### An example, from start to end

The app that `pnk new` creates sells passes with prepaid rides. Say that it gets a web page, with a form to use some of
them. `inputs` isn't built yet: what it gives here is what it will say.

**What does the call take?** Someone about to write the form asks the module:

```ruby
Passes.inputs(:use_rides)
# {pass_id: {type: Pinky::Id, of: "Passes::Pass"}, rides: {type: Integer, min: 1}}
```

**The form is built from the answer.** The person types a number of rides, and the page knows which pass it shows:

```ruby
def field(name, input)
  return "#{name}: the #{input[:of]} that the page shows" if input[:type] == Pinky::Id

  %(<input name="#{name}" type="number" min="#{input[:min]}">)
end

puts Passes.inputs(:use_rides).map { |name, input| field(name, input) }
# pass_id: the Passes::Pass that the page shows
# <input name="rides" type="number" min="1">
```

**The page then makes the call,** with a value for each of those names:

```ruby
pass = Passes.issue(rides: 10).value[:pass_id]
Passes.use_rides(pass_id: pass, rides: 3).ok? # true
```

**A form written by hand is held to the call by a test.** `SENT` is what the page sends:

```ruby
class UseRidesFormTest < Minitest::Test
  SENT = %i[pass_id rides]

  def test_the_form_sends_what_the_call_takes
    assert_equal Passes.inputs(:use_rides).keys.sort, SENT.sort
  end
end
```

The day `use_rides` takes one more input, this test fails, before a person's click is refused with `:invalid_input`.

**A misspelled name raises,** and says what to do:

```ruby
Passes.inputs(:use_ride)
# ArgumentError: Passes exposes no call use_ride. Did you mean use_rides?
# Next: write one of the calls it exposes: issue, use_rides, show_pass.
```

The same example, as who asks whom:

```mermaid
sequenceDiagram
  actor Person
  participant Page as The page
  participant Passes
  Page->>Passes: inputs(:use_rides)
  Passes-->>Page: pass_id, an id of Passes::Pass, and rides, a whole number from 1
  Page-->>Person: a form that asks for rides
  Person->>Page: 3
  Page->>Passes: use_rides(pass_id: pass, rides: 3)
  Passes-->>Page: ok
  Note over Page,Passes: With the name misspelled
  Page->>Passes: inputs(:use_ride)
  Passes-->>Page: ArgumentError, and Next: write one of the calls it exposes
```

### New names

| Name | Meaning | Source |
|---|---|---|
| **`inputs`** | A method of every Pinky module: what a caller passes to one of its calls. | "Input" is RFC 0004's word for these values, and the DSL's. |

### What it answers

With the ferry company of RFC 0008:

```ruby
Crossings.inputs(:schedule)
# {name: {type: String}, capacity: {type: Integer, min: 1}}
Crossings.inputs(:depart)
# {sailing_id: {type: Pinky::Id, of: "Crossings::Sailing"}}
Crossings.inputs(:board_with_pass)
# {pass_id: {type: Pinky::Id, of: "Passes::Pass"}, passengers: {type: Integer, min: 1},
#  sailing_id: {type: Pinky::Id, of: "Crossings::Sailing"}}
```

- **A frozen hash, by input name.** `keys` alone answers "which inputs". A call without inputs gives an empty hash.
- **Each input has its `type`:** `Integer`, `String` or `Pinky::Id`. `min` and `max` are there only when it has them.
- **`of` is there when only the id of one aggregate will do.** It is the aggregate's full name, as text, since the class
  itself is private to its module. A `field :target, Pinky::Id` takes an id of any aggregate, so it has no `of`. When
  parts of a flow share an id, `of` is there if any of them needs that aggregate's id.
- **For an operation,** its own id comes first, unless it creates.
- **For a flow,** it is what the flow asks the caller for: what its parts need and no earlier part answers, under the
  flow's own names. The ids its parts need are among them. It is the same as what a call to the flow must pass.
- **For a listing,** it is the listing's input.

The order is the one in which a call judges them. Every input is required today, so nothing says so. If optional inputs
come, their RFC adds a key. **A new key in an input's hash is a compatible change,** so a test should compare the keys it
needs, and not a whole inner hash.

### A name that isn't exposed

It raises `ArgumentError`, with a `Next:` line. An empty hash would read as "this call takes nothing".

| Name | What it says | `Next:` |
|---|---|---|
| Not exposed, or misspelled | The module exposes no such call, and the name that was probably meant | One of the names it exposes |
| Exposed to flows only | Nobody can call it alone | Ask for the inputs of a flow that uses it |

A call that exists and isn't exposed gets the first answer, so nothing private is given away. The name that was probably
meant is only looked for among the calls exposed to everyone.

**To ask whether a call exists, use `exposes`,** and don't rescue the error. A flow that is exposed and whose parts don't
fit together raises `ArgumentError` too, the first time it is used.

### What it doesn't say

- **Guards, refusals and answers.** The contract file records those (RFC 0008), and no app has asked to read them from
  Ruby.
- **A limit that only a guard keeps,** such as the length of a text.

**An app's own `def self.inputs` in a module replaces Pinky's,** with no error.

## Contract changes

- `Pinky::Module#inputs`: new — an app can check, show or document a call without Pinky's private methods. *Compatible*,
  except for the next line.
- `exposes :inputs`: refused, as for any name that is a method of every module — the two would clash. *Breaking* for an
  app with a call of that name. Nothing is released.
- A key added later to an input's hash: *compatible* — the hash can say more without a new method.

## Rule changes

None.

## Migration path

None. A test that calls a private method can call `inputs` instead.

## Prior art

- **Ruby's `Method#parameters`** answers the same question for a method, as a list of kinds and names. It can't serve
  here: a module's calls take `**values`, and it knows neither types nor limits.
- **Sorbet** checks that code calls a method with the right types, before it runs and while it does. It
  [doesn't know a method made with `define_method`](https://sorbet.org/docs/rbi), as a module's calls are, until a
  signature is written or generated for it. Its runtime can be asked for such a signature, which has names and types, and
  no limits such as `min: 1`. `inputs` answers from what the app has declared already, and checks no code. An app can
  use both.
- **The contract file** (#27, in #210) lists the same inputs for each call. `inputs` gives them without running a check.
- **A throwaway sketch** of about 15 lines gave the three answers above, on a small ferry app from Pinky's own tests.

## Grounding

- **Fowler, *Domain-Specific Languages*, the semantic model.** The declarations already build plain data. This gives an app
  a small part of it, instead of having it read Pinky's classes.
- **Ousterhout, *A Philosophy of Software Design*, information hiding.** That the id is added apart from the declared
  fields is a detail of Pinky, and today a caller has to know it. **Departure:** in "Define errors out of existence", he
  would rather have no error. Here an empty answer would be wrong, and a test that trusts it would pass.
- **Evans, *Domain-Driven Design*, published language.** What a module exposes is its published language, so what a call
  takes belongs to it. The aggregates' classes don't, hence a name as text.

## Alternatives

1. **Do nothing.** Apps go on calling a private method, or read the contract file, which exists only once a check passed.
2. **Make `Module#operation` public.** It gives the class, and with it everything the class has. The id would still be
   missing.
3. **Give the ids in `input.fields`.** One reader fewer. But a guard's `input` doesn't have the id, so the two would
   disagree.
4. **A list of objects with readers.** It would add a public class. A hash of plain values needs none.
5. **Answer for what is exposed to flows too.** A flow in another module might use it. No app has asked, and it can be added
   later without breaking anything.

## Unresolved questions

None that block acceptance.

## Discussion

### Before this RFC opened

- **The to-do app's lead** asked for one public answer to "what does a caller pass?", ids included, on #6.
- **Issue #27** asked for the reader as part of the contract file's work. RFC 0008 says that a new entry in its list needs
  an RFC, so it was taken out of #27 and is proposed here.

### First round

Both leads who reviewed it approve, and nothing blocks.

- **The to-do app's lead:** `inputs(…).keys` replaces both workarounds in its test. Taken: a flow's inputs are the same as
  what a call to it must pass, so a rename on a `part` line needs no explanation.
- **The print farm's lead** built a throwaway `inputs` from this text, and compared it with real calls to all 24 calls of its
  app: 449 checks, and no difference. Taken:
  - a part that creates needs no id, so "the ids of its parts' aggregates" was wrong;
  - what `of` says when parts share an id;
  - a new key is compatible;
  - use `exposes` to ask whether a call exists, and where the suggested name comes from;
  - a limit that only a guard keeps isn't there;
  - an app's own `inputs` replaces Pinky's. It asked for no change there, and the gap is named.

### After the reviews

- **Sophie (decider)** asked for a code example of using what is proposed, for a call diagram, and how this differs from
  Sorbet. Taken: the example and the diagram open the Design, and Sorbet is in Prior art. No decision changed.
