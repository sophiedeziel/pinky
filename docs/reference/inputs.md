# `inputs`: what a caller passes to a call

`inputs` is a method of every Pinky module. It says what a caller passes to one of the calls that the module exposes to
everyone: each input's name, its type and its limits. A form, a page of API documentation or a test can be built from it.

**Argument:** the name of the call, a Symbol.

**Example,** with the app that `pnk new` creates:

```ruby
Passes.inputs(:use_rides)
```

```text
{pass_id: {type: Pinky::Id, of: "Passes::Pass"}, rides: {type: Integer, min: 1}}
```

**What it gives:** a frozen hash, by input name, in the order in which a call judges them. Every input is required. A call
without inputs gives an empty hash.

| Key | What it says | When it is there |
|---|---|---|
| `type` | `Integer`, `String` or `Pinky::Id` | Always. |
| `of` | The full name of an aggregate, as text | When Pinky knows that only the id of that aggregate will do. |
| `min`, `max` | The limits of a number, both allowed | When Pinky knows that a number past them is refused. |

**An id without `of` can still be refused for its kind.** In a flow, a part can take an id of any aggregate and answer it
again under the same name. A later part may then need the id of one aggregate, and the call refuses any other. In the same
way, a number without `min` or `max` can be refused for a limit that only a later part has.

A later version may add a key. So a test compares the keys it needs, and not a whole inner hash.

**What each kind of call asks for:**

| Call | Its inputs |
|---|---|
| An operation that creates | The fields of its `input`. |
| An operation that changes or reads | The id of its aggregate, then the fields of its `input`. |
| A flow | What its parts need and no earlier part answers, under the flow's own names. |
| A listing | The fields of its `input`. |

**What it doesn't say:** guards, refusals and answers. A limit that only a guard keeps, such as the length of a text, isn't
there either.

**What it refuses,** each with an `ArgumentError`:

- a name that the module doesn't expose:

  ```text
  Passes exposes no call use_ride. Did you mean use_rides?
  Next: write one of the calls it exposes: issue, use_rides, show_pass.
  ```

- a call exposed to flows only, which nobody can call alone. Here a module `Crossings` exposes `board` that way:

  ```text
  Crossings exposes board to flows only, so nobody can call it alone.
  Next: ask for the inputs of a flow that uses it.
  ```

- a call whose class isn't declared whole, with the same message as when it is called.

To ask whether a call exists, use `exposes`, which lists the calls: `Passes.exposes.include?(:use_rides)`.

**A module can't expose a call named `inputs`,** since every module has this method.

**Decided in:** [RFC 0020](../../rfc/0020-what-a-caller-passes.md)
