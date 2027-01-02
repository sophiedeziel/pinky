# RFC 0015: Use the established names

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#109
- **Amends:** RFC 0001 (how an RFC chooses a name), RFC 0008 (`offers` becomes `exposes …, to: :flows`; "public surface"
  becomes "public API"), RFC 0006 ("history" becomes "event stream"), RFC 0013 ("kind" of file becomes plain words).
  RFC 0004, 0007, 0010, 0011, 0012 and 0014 change only in their wording
- **History:** draft 2026-12-25 · discussion 2026-12-25 · accepted 2026-12-25 (merged as PR #109) · corrected migration
  command (PR #132) · corrected migration command again (PR #150) ·
  amended 2027-01-01 by RFC 0037 (row 5: the constant becomes `Pinky::BoundedContext`, and the word "module" stays)

## Summary

Where a concept of Pinky's already has an established name that means the same thing, Pinky uses it. This RFC goes
through Pinky's words one by one. Four change: `offers`, "public surface", "history", and one of the two meanings of
"kind". Only `offers` is code that an app writes. The others stay, because they are already established, or because the
usual term means something slightly different. For those, the docs give the usual term once. From now on, an RFC that
adds a name has to look for an established one first.

## Motivation

Sophie, on #91: "Let's use 'official' names when they exist. Using too much internal jargon obfuscates the concepts and
the understanding of the framework."

A word of our own costs a reader twice. They have to learn it, and what they already know doesn't help them. The leads
of the four apps said in #100 where that happened:

- **`offers`** is the word a new reader asks about, or can't guess, for two of them. A third found that it reads like
  `exposes`. The newcomer among them needed one read for the pair, and said that "public / internal" would need none.
- **"kind"** made one of them read an error message twice, because their own project had a field called `kind`.
- **"refusal" and "listing"** were clear to that newcomer from the first day.

This comes before v0.1.0 because nothing is released. Later, each rename of a keyword takes a deprecation and two minor
releases (RFC 0001).

## Design

### How each word was judged

1. **Does the usual term mean exactly the same thing?** If it is slightly off, it misleads the readers who know it, and
   that is worse than a new word.
2. **Who reads it?** An app's developer reads the DSL and the messages. Someone who knows model checking or event
   sourcing reads the RFCs and the reference.
3. **What does a change cost?** Lines in Pinky, and lines in the four apps.

### What changes

**Each row can be refused alone,** with a comment that gives its number. Each one's changes to the earlier RFCs are a
commit of their own in this pull request, so a refused row is taken out before the merge, and no other row depends on
it. Rows 5 to 17, further down, are the words that stay. A comment on one of those can ask for the rename instead.

The "Discussion" sections of earlier RFCs keep the words they were written in.

| # | Today | Becomes | Source | Touches |
|---|---|---|---|---|
| 1 | `offers :use_rides`, "offered" | `exposes :use_rides, to: :flows`, "exposed to flows" | Java's qualified `exports … to …` (Java Language Specification 21, §7.7.2) | **DSL**, messages, docs, RFC text |
| 2 | public surface | public API | Semantic Versioning 2.0.0, rule 1 | Docs and RFC text |
| 3 | history (of an aggregate) | event stream | Young, *CQRS Documents*, p. 33; Chassaing, "Functional Event Sourcing Decider" | RFC text, internal code |
| 4 | kind (of file) | plain words: "what a file defines", or the places by name | None found, so plain words | Two messages, a comment in `pnk new`'s `app.rb`, RFC text |

#### 1. `offers` becomes `exposes …, to: :flows`

```ruby
module Passes
  extend Pinky::Module
  exposes :issue, :show_pass
  exposes :use_rides, to: :flows
end
```

The meaning doesn't change: other modules' flows may use the operation, and nobody can call it alone. The line now says
so. Java has the same idea under one verb: `exports` opens a package to everyone, and `exports … to …` only to those it
names.

- A module has at most one line of each form, as today.
- `to:` takes `:flows` and nothing else. Any other value is refused, so a later RFC can give it one.
- **Not `internal`,** which was suggested. In C#, `internal` means "only inside this assembly". An operation exposed to
  flows is used from *outside* its module.
- **Not `public` and `private`.** Ruby's modules already have methods with those names, and they do something else.

#### 2. "Public surface" becomes "public API"

RFC 0001 adopts Semantic Versioning, whose first rule is that the software "MUST declare a public API". RFC 0008's list
is that declaration. It includes more than Ruby methods: a command line, file names and refusal codes. So RFC 0008's
list stays the definition, and only its name changes. RFC 0008 keeps its file name, so that links to it still work.

#### 3. "History" becomes "event stream"

All the events of one aggregate, in order, are what event sourcing calls its event stream. RFC 0006's own Grounding
already says "one stream of events per aggregate". It isn't a word of the DSL, so no app's code changes. It will matter
to whoever writes a store.

"History" stays where it is plain English, as in "stored history must keep reading after an upgrade" (RFC 0001).

**A risk to name:** event *streaming*, as in Kafka, is something else, and people confuse the two. RFC 0006's definition
says that the stream belongs to one aggregate.

#### 4. "Kind" keeps one meaning

| Meaning today | Where | Decision |
|---|---|---|
| An aggregate's class, such as `Pass` | RFC 0006, and `per_kind:` in RFC 0012 | **Stays.** It is close to Ruby's own `kind_of?`. The docs add the usual term, *aggregate type*. |
| What a file defines: events, an aggregate, an operation, a flow or a listing | RFC 0013 | **Goes,** for plain words |

The second is the one that confused a reader. Two messages use it, and they now name the places instead:

| Today | Becomes |
|---|---|
| move the class in `<file>` to the folder of its kind. | move the class in `<file>` to the place for what it is: events.rb, aggregates/, operations/, flows/ or listings/. |
| take what needs it out of `<file>`, which loads before every kind, or correct the name. | take what needs it out of `<file>`, which loads before the modules' events and classes, or correct the name. |

"Kind" also stays as an everyday word, as in "a kind of step" (RFC 0007).

**RFC 0013's text was changed after this RFC's merge.** #101 rewrote the same lines, to replace "page" with "the
module's file", so rows 1, 2 and 4 were applied to RFC 0013 in a pull request of their own. So was row 4 to the one line
of RFC 0014 that said "the module's kinds".

### What stays, and the usual term to give once

These words stay in the DSL and the messages. The docs give the usual term where the word is first explained, so that a
reader who knows it recognises the concept, and one who doesn't can look it up.

| # | Word | Usual term | Why it stays |
|---|---|---|---|
| 5 | **module** | bounded context (Evans) | It is Ruby's word for the thing an app writes. Evans also uses "module", for a grouping *inside* a context (*DDD Reference*, p. 15), so RFC 0004 now says which one Pinky means. |
| 6 | **operation** | command, for one that creates or changes | Evans uses "operation" for both sides: functions that return results, and commands that change state (*DDD Reference*, p. 21). A Pinky operation can also read, which a command never does. And a command is usually only the message, a name and its data (Young, p. 11). A Pinky operation also holds the guards and `decide`. |
| 7 | **read** | query | It is the noun of the keyword `reads`, so a message and the code use the same word. |
| 8 | **listing** | query, over many aggregates | See below. |
| 9 | **guard** | guard (Dijkstra; W3C's SCXML), close to a precondition | See below. |
| 10 | **answer** | result, as in a Result type | A call does return a result: a value or a refusal. But an app never writes the name of that object, only `ok?`, `value` and `refusal`. A rename would only change the keyword `answers`, on 48 lines of the four apps, for a word that nobody in #100 found unclear. |
| 11 | **unconfirmed case** | counterexample to induction, CTI | Not the same set. A CTI is any state from which one step breaks the rule (Bradley, "Understanding IC3", p. 3). If the search reached that state, Pinky reports a real counterexample. An unconfirmed case is a CTI that the search *didn't* reach. |
| 12 | **run**, **step** | the same; also "trace" and "transition" | Both are established. "The associated sequence of steps is called a run" (Fischer, Lynch and Paterson, 1985, p. 377). A pair of successive states "is called a step" (Lamport, *Specifying Systems*, p. 16). |
| 13 | **steps covered** | depth | It is what TLC calls the depth of its breadth-first search. But TLC counts the *states* on a path (*Specifying Systems*, p. 254), and Pinky counts steps, so the numbers differ by one. "Steps covered" has the unit of `steps:`, the bound it is compared with. |
| 14 | **searched** | bounded model checking | It is short, and it doesn't sound like a proof. Two leads found that alone it doesn't say "within bounds". So wherever a person reads it, the bounds are beside it: "searched, up to 5 steps". |
| 15 | **part** (of a flow) | step, in a saga | RFC 0008 chose it because "step" already means a move of a run, and "a crash can fall between steps" must never be read as "inside a flow". That reason still holds. |
| 16 | **flow** | none exact | A saga is a sequence of separate transactions, with others that undo them if it stops halfway (Garcia-Molina and Salem, 1987). A flow is one transaction, so there is nothing to undo. |
| 17 | **refusal** | rejection | Young says that a command may be rejected (p. 12). "Refused" means the same, and all four leads want to keep it. |

**Already established, with nothing to add:** aggregate, event, state, `decide`, `evolve`, invariant, postcondition,
violation, state machine, store, transaction, search, proof, counterexample, vacuous.

#### Why "guard" isn't "precondition"

`requires` is Meyer's keyword, and it stays. But his precondition isn't quite what Pinky checks:

- **In Design by Contract, a broken precondition is a bug in the caller** (Meyer, 1992, p. 44). The routine relies on
  it, and shouldn't test it again.
- **In Pinky, a call that fails a guard is normal.** Pinky tests it on every call, and the caller gets a refusal with a
  next step. A full ferry is nobody's bug.

"Guard" has the right meaning, and it is established too. It is the condition under which a command or a transition may
go ahead: Dijkstra's guarded commands (1975), and the "guard condition" of a transition in SCXML. Pinky already has a
machine and a status guard, so the word fits.

The docs say: "a guard is like a precondition, except that failing it is a normal answer and not a bug". `ensures` needs
no such note: a broken postcondition is a bug in the operation, in Pinky as in Meyer.

#### Why `Pinky::Listing` isn't `Pinky::Query`

This is the closest call. Three of the four leads lean towards "query", and the newcomer among them found "listing"
clear at once.

- **"Query" is right, but too wide.** A query returns a result and changes nothing (Fowler, "Command Query Separation").
  That is true of a listing, and of an operation with `reads`. If only the first were a `Pinky::Query`, a reader who
  knows the term would ask why `ShowPass` isn't one.
- **It would make a true sentence false.** Nothing is decided from a listing (RFC 0006). But a flow's rules do see other
  modules through their reads, and those are queries.
- **"Projection" and "read model" are wrong today.** A projection interprets events to build a view, usually a stored
  one, the read model (Dudycz, "Guide to Projections and Read Models"). A listing reads the states there are, and stores
  nothing. Both words stay free for when Pinky has them.

So "query" is the family, and a read and a listing are its two members. The docs say exactly that. If the leads prefer
the official word in the code, the consistent way is one `Pinky::Query` for both (Alternatives 2). That is a design
change, not a rename.

### A standing rule for new names

RFC 0001 asks every RFC to list its new names. It now also asks where they come from, and the template says so:

> Check for an established term first, and cite it. Coin a word only when none fits, and say why.

"Established" means Ruby's own docs, Rails or a widely used gem, or the literature of the field. The term has to mean
the same thing: a close one is mentioned, not used.

And one rule for messages, asked for in #100: **a message uses only words that the DSL or an RFC's "New names" table
has,** and the docs explain each of them. So a reader can search the docs for what they just read.

### Work that follows

Each becomes an issue once this RFC is accepted:

1. `exposes …, to: :flows` in the core, its signatures, its messages and Pinky's test apps. `offers` is removed.
2. The two messages of row 4.
3. "Event stream" in the code and comments of the store, the search and the machine.
4. The docs: a short glossary with one line per word of this RFC, and the usual term where each word is first explained.
5. "Searched" is always printed with its bounds, in `pnk check` and `pnk explain`.
6. One comment in the `app.rb` that `pnk new` writes, which says "in the order of their kinds". Nothing else there uses a
   word that changes.

## Contract changes

- `offers`: removed, replaced by `exposes …, to: :flows` — a reader couldn't guess it. *Breaking.* Nothing is released,
  so it goes without a deprecation.
- `exposes`: takes `to: :flows` — it says who may use the operation. *Compatible.*

Messages also change, and their wording isn't public (RFC 0008).

## Rule changes

None. No guarantee, and nothing about how a call is judged, changes.

## Migration path

**Row 1 is the only one that touches an app's code.** From the app's folder:

```sh
if git diff --quiet HEAD; then
  git ls-files -z 'app/*.rb' | xargs -0 ruby -e '
    ARGV.each do |file|
      old = File.binread(file)
      new = old.gsub(/^( *)offers (:[a-z0-9_]+(?:, *:[a-z0-9_]+)*)( *#.*)?$/, "\\1exposes \\2, to: :flows\\3")
      File.binwrite(file, new) unless new == old
    end'
else
  echo "Not run: this needs a git repository with nothing uncommitted." >&2
  false
fi
```

It edits only the `.rb` files under `app/` that git tracks, and writes no backup: git is the backup, and
`git checkout -- app` undoes it. So it doesn't run while a tracked file has uncommitted changes. It doesn't touch a file
that git doesn't track, such as a backup of yours. It keeps a comment at the end of a line. A line that continues on the
next one is left alone, and the app then says what to write. If `load_app` then refuses a backup of yours under `app/`,
move it elsewhere. Then run the tests.

| App | `offers` lines to change |
|---|---|
| shop | 3 |
| social network | 2 |
| to-do | 4 |
| print farm | 0 |

A test that checks the wording of Pinky's message about a call that is only offered has to follow the new wording.

**Rows 2 to 4** ask nothing of an app's code.

## Trial

**Row 1 was tried on copies of the four apps,** at `a1fd23b` (shop), `defa470` (social network), `e8fa3e5` (to-do) and
`2312333` (print farm). They ran against a throwaway version of Pinky's core that takes `to: :flows`, made from
`08f4522`. The apps' slow search and proof tests were left out.

| App | Tests | Result |
|---|---|---|
| shop | 102 | 5 failures, explained below |
| social network | 52 | all pass |
| to-do | 75 | all pass |
| print farm | 28 | all pass, with nothing to change |

- **Four of the shop's failures** check the words "offers … to flows only" in Pinky's message.
- **The fifth comes from the trial.** That test starts `pnk` as a separate program, which loaded the unchanged Pinky.

All 257 tests pass on the same copies before the change. The throwaway version shows that the spelling works. It isn't
the implementation, and Pinky's own tests weren't run on it.

## Prior art

**How often each word is used,** in the Ruby files of the four apps at the commits above, and in Pinky's `lib/` at
`08f4522`:

| Word | Lines in the four apps | Lines in Pinky's `lib/` |
|---|---|---|
| `offers` | 9, in 9 files | 23, in 4 files, with "offer" and "offered" |
| history | none in the DSL | 44, in 6 files, one of them a message |
| public surface | none, but two READMEs use it | 1 comment |
| `Pinky::Listing` | 16 classes | 67, in 13 files |

The apps also have 55 lines of `requires`, 48 of `answers` and 40 of `part`.

**Sources read for this RFC,** besides those in the canon:

- Greg Young, [*CQRS Documents*](https://cqrs.files.wordpress.com/2010/11/cqrs_documents.pdf) (2010)
- Oskar Dudycz, ["Guide to Projections and Read
  Models"](https://event-driven.io/en/projections_and_read_models_in_event_driven_architecture/) and ["Event Streaming
  is not Event Sourcing!"](https://event-driven.io/en/event_streaming_is_not_event_sourcing/)
- Martin Fowler, ["Command Query Separation"](https://martinfowler.com/bliki/CommandQuerySeparation.html) (2005)
- Aaron Bradley, ["Understanding IC3"](https://theory.stanford.edu/~arbrad/papers/Understanding_IC3.pdf) (2012)
- Michael Fischer, Nancy Lynch and Michael Paterson, ["Impossibility of Distributed Consensus with One Faulty
  Process"](https://groups.csail.mit.edu/tds/papers/Lynch/jacm85.pdf) (1985)
- Edsger Dijkstra, ["Guarded commands, non-determinacy and formal derivation of
  programs"](https://www.cs.utexas.edu/~EWD/transcriptions/EWD04xx/EWD472.html) (1975)
- Hector Garcia-Molina and Kenneth Salem, ["Sagas"](https://www.cs.cornell.edu/andru/cs711/2002fa/reading/sagas.pdf)
  (1987)
- The [Java Language Specification 21, §7.7.2](https://docs.oracle.com/javase/specs/jls/se21/html/jls-7.html), C#'s
  [`internal`](https://learn.microsoft.com/en-us/dotnet/csharp/language-reference/keywords/internal), and W3C's [SCXML,
  §3.5](https://www.w3.org/TR/scxml/)

## Grounding

- **Evans, *Domain-Driven Design*, ubiquitous language, modules and bounded contexts.** One language for the code, the
  docs and the people. A framework has two: its own, and its field's. This RFC makes the first borrow from the second.
  **Departure:** a Pinky module is a bounded context, where his modules sit inside one. Ruby had already taken the word.
- **Meyer, "Applying 'Design by Contract'" (1992).** `requires` and `ensures` are his. **Departure:** a guard is tested
  by the operation, and failing it is an answer. That is why it is called a guard.
- **Young, *CQRS Documents*, and Chassaing, "Functional Event Sourcing Decider".** Command, query and event stream.
  **Departure:** they separate commands from queries, and in Pinky both are operations.
- **Lamport, *Specifying Systems*, ch. 2 and 14.** Step, and the depth of a breadth-first search.
- **Biere and others, "Symbolic Model Checking without BDDs" (1999).** Bounded model checking. **Departure:** they hand
  the bounded question to a solver, and Pinky's search visits the states one by one, as TLC does. The bound is the same
  idea.
- **Ousterhout, *A Philosophy of Software Design*, choosing names.** A name should be precise, and used for one thing
  only. That is the case against two meanings of "kind", and for keeping `part`.

## Alternatives

1. **Do nothing.** The docs could explain `offers` and "kind". But every new reader would pay for it, and after v0.1.0 a
   rename costs a deprecation.
2. **One `Pinky::Query` for reads and listings.** Operations would then only create or change, and would be exactly
   commands. It is the most standard shape. But it moves every read out of `Pinky::Operation`, needs a way to say "one"
   or "many", and has to settle whether a query can be part of a flow. It deserves its own RFC. If it is wanted, it
   should come before v0.1.0.
3. **Rename `Pinky::Listing` to `Pinky::Query` and nothing else.** Cheap: 16 classes in the apps, and the folder
   `listings/`. Not taken, for the reasons under row 8.
4. **Take every standard term:** command, query, precondition, projection, result, trace, depth. Familiar to an
   architect. But several mean something slightly different here, and most of Pinky's readers know Ruby, not CQRS or
   model checking.
5. **`shares` instead of `offers`.** One word, and warmer. But it still doesn't say with whom.

## Unresolved questions

1. **Row 8:** does "listing", explained once as a query over many aggregates, answer the need? Or is Alternative 2 worth
   an RFC before v0.1.0?
2. **Row 1:** does `exposes :use_rides, to: :flows` say enough to someone who has never seen it?

## Discussion

### Before this RFC opened

- **Sophie (decider),** on #91: use official names when they exist. That is this RFC. She asked for one RFC, with a row
  for each rename, so that she can accept or refuse each one.

On #100:

- **tickoff (lead),** as a newcomer: "refusal", "listing" and the pair `exposes` and `offers` were clear, and "kind" and
  "part" tripped it. Taken for "kind". "Part" stays, for RFC 0008's reason. "Searched" alone doesn't say "within
  bounds": taken, the bounds are always beside it. Messages should use words that the guide has: taken, as a rule.
- **printfarm (lead):** keep "refusal", "searched" and "kind". The pair `exposes` and `offers` reads alike: taken, in
  row 1. Consider "query" for a listing: see row 8. Weigh "step" against "part": weighed, and "part" stays.
- **chirp (lead):** a beginner can't guess `offers`. Taken, with another spelling than the `shares` or `internal` it
  suggested. Keep `requires`, and call it a precondition in the docs: taken in part, since the two differ. "Query" for a
  listing, and "projection" kept free: the second is taken, and row 8 answers the first. It would prefer "step" to
  "part", and "bounded" to "searched": see rows 15 and 14.
- **storefront (lead):** "offers" is the word a new reader asks about. Taken. Keep "part" and "refusal", and have the
  guide name bounded model checking once. Taken. It would pick "query" for a listing: row 8 says why not.
