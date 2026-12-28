# RFC 0016: Planning with the spec: the footprint, pending rules, the ratchet

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#NNN
- **Amends:** RFC 0008 (in an app's own changes, `pnk diff` can now give a verdict), RFC 0012 (`pinky.yml` gains
  `accept:`)
- **History:** draft 2026-12-28 · discussion 2026-12-28

## Summary

An app's rules can guide its work from the plan to the release: find what a feature touches, write its rules first, let
the check correct the design, and then never lose a rule by accident. This RFC adds one tool for each of those steps
that lacks one. **Only the last is in v0.1.0: the ratchet.** `pnk diff BASE --ratchet` fails when a change weakens a
guarantee, unless the change itself records why. The other three come after v0.1.0: the **footprint** of a feature,
**pending rules**, and counterexamples printed as tests. For those, this RFC settles what they mean and what they must
never do. A short RFC settles each one's exact form when it is built.

## Motivation

Sophie asked for "the tools to plan the work ahead, define the spec that will be implemented and then
use that spec as a ratchet during the development". Her model is how people work with TLA+: model the risky part, add
what must always hold, let the checker correct the design, then keep the checker running as the code changes.

In TLA+, the specification is a separate document, and the code can drift away from it. In Pinky, the rules sit in the
code that runs (RFC 0007). So most of that way of working is there already, and what is missing is small:

- **Nothing stops a guarantee from getting weaker.** RFC 0008 sorts every change to a contract, but in an app's own
  changes the result is only a report. A rule that someone deletes to make a check pass looks like any other green
  change.
- **A rule can't be written before the code that keeps it.** The check would fail until the whole feature works. One app
  planned its next milestone by building a throwaway model of it on Pinky, measuring which rules were proved, and
  deleting the model. Its spec then says that those levels are true of the app only once the build proves them again.
- **Nobody can ask what a feature touches.** The answer is in the declarations, and people look for it by hand.

## Design

### The way of working

| Step | What does it | When |
|---|---|---|
| 1. Pick the risky part | A person. No tool knows what would hurt most. | today |
| 2. Find what it touches | The footprint | after v0.1.0; by hand until then |
| 3. Write what must always hold | Rules, marked `pending:` | after v0.1.0; in the app's spec until then |
| 4. Correct the design until it holds | `pnk check` | v0.1.0 |
| 5. Turn counterexamples into tests | `pnk check` prints them | after v0.1.0; copied by hand until then |
| 6. Keep every guarantee | **`pnk diff BASE --ratchet`** | **v0.1.0** |
| 7. Check what really happened against the rules | Not designed here | see "Left to later RFCs" |

### New names

| Name | Meaning | Source |
|---|---|---|
| **ratchet** | A check that lets a measure get better and never worse. Here, the measure is what an app guarantees. | An established name in development tools: Spotless's `ratchetFrom 'origin/main'`, and qntm, "Ratchets in software development" |
| **`--ratchet`** | The option of `pnk diff` that turns it on. | The same |
| **`accept:`** in `pinky.yml` | The list of losses that a change makes on purpose, each with its `because:`. | RFC 0008's words for the same act on a rule |
| **footprint** | The state a feature reads or writes, everything else that writes that state, and the rules about it. | Separation logic calls the state a program accesses its footprint. **Wider here:** it adds the other writers and the rules, which is what change impact analysis looks for. |
| **pending** | Said of a rule that is written and checked, but not promised yet. | RSpec's `pending` |

**Why not `--gate`?** RFC 0009 removed "the gate", which ran the apps in Pinky's CI. The same word for something else
would confuse whoever reads both.

### The ratchet, in v0.1.0

Before a change is merged, the app's CI, or whoever reviews it, runs two commands:

```sh
bundle exec pnk check && bundle exec pnk diff origin/main --ratchet
```

The first one writes the contract files from the code, so that the second compares what the code really does. Alone,
`diff` trusts the files it finds.

**It compares with the point where the change left `BASE`,** which Git calls the merge base. A rule that somebody else
added to `main` this morning is then not reported as lost by a branch that started yesterday.

**What fails, and how each one gets through:**

| What got weaker | It passes when |
|---|---|
| A rule's level is lower | the rule has `accept:` at that level or below, with `because:` (RFC 0008), also if it had it already: an accepted level is a floor |
| A rule is gone | `pinky.yml` says so |
| A guard or a refusal code is gone, and the rules it protected aren't all proved | `pinky.yml` says so |
| The search is smaller: a lower bound, or fewer steps covered (RFC 0012) | `pinky.yml` says so |

**Why the third row stops at "proved".** RFC 0008 calls a refusal that is gone *compatible*, and for a caller it is. But
the guard may have protected something. If at least one rule names its code, and every such rule is still proved, then
nothing was lost, and the prover has shown it. Otherwise the rule was only searched, or no rule names the code, and a
person should look. This also lets someone reword a guard freely while its rule stays proved.

**What doesn't fail.** A breaking change, such as a new guard or a new required input, is listed as today. It asks more
of the callers, and what an app promises them stays its own decision (RFC 0008). A new or stronger rule passes, and the
next change is compared with it. That is how the ratchet advances.

#### Recording a loss

A lower level already has its place: `accept:`, beside the rule. A rule that is gone has no line left to carry a reason,
so the reason goes in `pinky.yml`:

```yaml
accept:
  Crossings::Sailing:
    - gone: "no more passengers are aboard than the ferry carries"
      because: "standing passengers are allowed since May, and the crew counts them"
  Crossings:
    - search: smaller
      because: "per_kind: 3 took 40 minutes, and the case it was for is proved now"
```

- **The key is where the rule or the guard was declared,** by its full Ruby name. For the search, it is the module.
- **`gone:` takes the sentence** of a rule or a guard, or a refusal code such as `:full`. A machine has no sentence, so
  it goes by its name, `machine status`. `gone: all` covers a class or a module that is removed or renamed, and `diff`
  still lists every rule it had.
- **`because:` is required,** and can't be empty.
- **A reworded rule needs an entry too.** It shows as one gone and one new (RFC 0008), and no program can tell that both
  sentences mean the same.
- **An entry counts only in the change that adds it.** One that was there before it permits nothing. So an old entry
  can't let the same rule go a second time, and an app may keep its entries as a record or delete them.
- **A mistake in the shape of `accept:` is exit code 2,** like any other mistake in `pinky.yml` (RFC 0012). A new entry
  that matches no loss is pointed out, and permits nothing.

Nobody has to remember any of this. Each failure ends with the exact lines to paste:

```text
weaker: a rule is gone
  Crossings::Sailing  "no more passengers are aboard than the ferry carries"  was proved
  Next: put the rule back. If it is gone on purpose, add this to pinky.yml, with the reason:
    accept:
      Crossings::Sailing:
        - gone: "no more passengers are aboard than the ferry carries"
          because: ""
```

**Why there, and not in the module?** It is the reason for RFC 0012: a module says what the domain does, and nothing in
the domain reads this. `pinky.yml` is checked in, so the loss and its reason are in the same review as the change.

**The ratchet doesn't decide who may accept a loss.** Whoever writes the change can write the entry too. What it
guarantees is that the loss is never silent: a reviewer sees one line that names it and says why.

#### Exit codes

They keep the meaning of RFC 0008 and RFC 0011.

| Code | With `--ratchet` |
|---|---|
| 0 | Nothing is weaker, or every loss is recorded. |
| 1 | At least one loss isn't recorded. |
| 2 | There is no answer: `BASE` isn't a commit that Git has here, no contract file existed there, one can't be read, or `pinky.yml` has a mistake. |

A CI that fetches only the latest commit doesn't have `BASE`, so it gets 2, with a `Next:` line that says to fetch it. A
module that has no contract file in `BASE`, while others do, is new.

Without `--ratchet`, `pnk diff` doesn't change: exit code 1 for any breaking or weakening difference. That is still the
command to run after an upgrade of Pinky (RFC 0009). If the upgrade itself lowers a level, the ratchet fails on that
change too, and it gets through the same way.

#### What the ratchet can't see

- **A rule made weaker under the same sentence.** RFC 0008 names this gap for guards, and rules have it too. On the
  ferry, the search was run after each change:

  | Loosened by one place | `pnk check`'s search |
  |---|---|
  | the guard alone | finds it: the rule breaks |
  | the rule alone | finds it: the guard now refuses too much |
  | **both, with the same sentences** | **finds nothing** |

  Only a reviewer can catch the last row. See question 2.
- **A level that drops to a floor accepted earlier.** A rule that was proved, and still had `accept: :searched`, passes
  when it becomes searched. Its reason is in the code, but it isn't new in this change, so `diff` lists the drop. The
  check asks to remove an `accept:` that is no longer needed (RFC 0008), which closes this gap.
- **A machine that allows more.** The contract doesn't list a machine's moves, so a new `from:` doesn't show.
- **A rule nobody wrote.** It is invisible here, as at every level (RFC 0004).
- **What the store promises, and how a call is judged.** RFC 0009 already leaves these to Pinky's tests and changelog.

### The footprint, after v0.1.0

**Start from the state, not from the code.** A feature is risky because of what else changes the same state, and a
search through the code for the feature's own name doesn't find that. The footprint is built in four moves:

1. take the aggregate that the feature reads or writes;
2. list every operation and flow that writes it, and every rule about it;
3. add what those flows read or write beside it;
4. repeat for each new aggregate, and stop at the module's boundary.

```text
$ pnk explain --touches Crossings::Sailing

Crossings::Sailing
  written by  Schedule, Board, Depart
              the flow BoardWithPass, with Passes::UseRides
  read by     ShowSailing, SailingsWithRoom
  rules       "no more passengers are aboard than the ferry carries"             proved
              the machine status                                                 proved
              "boarding takes exactly the places asked for"           (Board)    proved
              "every passenger who boards uses one ride"      (BoardWithPass)    searched
At the boundary
  Passes::Pass   any state that its own rules allow. Seen through Passes.show_pass.
```

The option takes an aggregate or an operation. For an operation, it starts from the aggregate it acts on.

**Why it stops at the module.** Without a stop, it says "everything". A sketch computed both on four apps, from their
declarations alone:

| App | Aggregates | Flows | Reached with no stop | Reached inside the module | Waiting at its boundary |
|---|---|---|---|---|---|
| print farm | 3 | 1 | 1 to 2 | 1 to 2 | 0 |
| shop | 5 | 6 | 5, except one that no flow uses | 1 to 2 | 0 to 4 |
| social network | 8 | 15 | 4 to 5 | 1 to 3 | 1 to 3 |
| to-do | 11 | 17 | **11, from any of them** | 1 to 2 | 1 to 7 |

**At the boundary, anything may happen that the other module's own rules allow.** That is a safe thing to assume,
because a state that breaks a rule is never stored (RFC 0004). If the feature's rules still hold, the other module needs
no reading. If they don't, the feature relies on something that the other module never promised, and that is a finding
about the design.

**It leaves nothing out of what is declared, and it can say too much.** Every write goes through an operation that names
its aggregate, so no writer is missed. But an operation declares the aggregate and not the field, so one that changes
another field is listed too.

**What it can't see,** and must say when it prints:

- outside systems, such as a payment provider whose message comes late, twice or never. Pinky has no word for them yet;
- the app's code that calls its modules, such as a web route or a job;
- a relation kept only as an id. A `Pinky::Id` field doesn't say which aggregate it points to;
- what the store promises (RFC 0006);
- the part of the feature that isn't written yet. The first move is always a person's.

**The footprint is for reading.** It doesn't change what `pnk check` plays: a module is still searched with every module
that flows link it to (RFC 0012).

### Pending rules, after v0.1.0

```ruby
invariant("a ferry in the workshop has nobody aboard", refusal: :in_workshop,
          pending: "workshop visits, planned for March") { |sailing| … }
```

`pending:` takes the reason, as RSpec's does, and it can't be empty. It goes on an invariant or a postcondition. A
machine can't be pending: it writes the status, so it can't be there without being enforced.

**A pending rule isn't a low level of guarantee. It is not promised yet.** `accept: :runtime` says "this holds, and only
the runtime checks it". `pending:` says "this doesn't have to hold today". So:

- **The check plays it and tries to prove it,** and shows its counterexample under a heading of its own, as feedback on
  the design. It doesn't fail for it.
- **The runtime doesn't enforce it.** Otherwise, a rule about next month's feature would stop today's calls.
- **The proof of another rule never assumes it.** A proof may assume every invariant only because the runtime never
  stores a state that breaks one (RFC 0007). That isn't true of a pending one.
- **It can justify a refusal,** so that a new guard and its pending rule can be written together.
- **The contract file records it as pending,** apart from what the module promises.

**It still needs something to be about.** A rule names fields, so the new fields come first, then the pending rules,
then the operations. What can be written early is the shape of the design, and not a rule about nothing.

**Promoting it is deleting `pending:`.** When the rule holds, the check says so, with a `Next:` line to delete it, as it
does for an `accept:` that is no longer needed. It doesn't do so by itself, for one reason: before the feature's
operations exist, nothing can break the rule, so it holds for the wrong reason. From the merge that deletes `pending:`,
the ratchet holds the rule. Putting `pending:` back counts as the rule being gone.

**The risk is that pending becomes a place to hide.** A rule that never gets promoted looks like a promise, and isn't
one. Three things work against that:

1. every `pnk check` lists every pending rule with its reason, even when all is well;
2. a new `pending:` changes the contract file, so it shows in review;
3. **`pnk check --strict-pending` fails if any rule is pending.** Cucumber has an option with the same name and meaning.
   An app runs it before a release, so nothing is released as pending.

The check doesn't print how old a pending rule is. The contract has to be the same on every machine (RFC 0008), and Git
already knows the date of the line.

### Counterexamples as tests, after v0.1.0

A counterexample is a run, and a run is a list of calls. So `pnk check` can print it as a test, ready to paste, with the
module's own call names. This is the ferry without its guard:

```ruby
def test_no_more_passengers_are_aboard_than_the_ferry_carries
  Pinky.from_empty do
    sailing_id = Crossings.schedule(capacity: 1).value[:sailing_id]
    answer = Crossings.board(sailing_id:, passengers: 2)

    assert_equal :full, answer.refusal&.code
  end
end
```

Today it fails with `Pinky::Violation`. With the guard back, it passes.

| Finding | What the test expects |
|---|---|
| A rule breaks | a refusal with the rule's code or, if it names none, a call that raises no violation |
| A guard refuses too much | `answer.ok?` |
| An unconfirmed case | **No test.** No run is known to lead there (RFC 0007), and the report says so. |

It is a suggestion. If the right correction is another `decide` instead of a guard, its author changes the last line. It
uses Minitest, which `pnk new` sets up. The value of keeping it is speed: it runs in milliseconds, and it names the
exact case. The rule remains the real protection.

### Left to later RFCs

| Topic | Why it waits |
|---|---|
| Checking real events against the rules: replaying what production stored through `evolve`, and testing every invariant | It needs a store on disk (RFC 0006). It is the last step of the way of working, and the one that finds what nobody modelled. |
| Outside systems in the footprint | Pinky has no concept for them yet. |
| The exact output of the footprint and of the printed tests | They follow from what the trials show. |

## Contract changes

**In v0.1.0:**

- `pnk diff`: takes `--ratchet` — an app can refuse a weaker guarantee in its own changes. *Compatible*: the command
  isn't built yet.
- `pinky.yml`: takes `accept:`, with `gone:`, `search:` and `because:` — a loss is recorded where a reviewer sees it.
  *Compatible.*

**After v0.1.0,** each one confirmed by a short RFC before it is built. All are *compatible*:

- `pnk explain`: takes `--touches` — it shows what a feature touches.
- `invariant` and `ensures`: take `pending:` — a rule can be written before it is promised.
- `pnk check`: takes `--strict-pending` — nothing is released as pending.
- `pnk check`: prints a test for each counterexample — a finding becomes a test without retyping it.

## Rule changes

No guarantee of Pinky's is removed or weakened. One is added: with `--ratchet`, a loss that the contract shows can't
pass without a record. Pending rules, when they come, are outside what is promised, and are always reported apart.

## Migration path

None. The ratchet is an option, and an app without it sees no difference. To adopt it, an app commits the contract files
that `pnk check` writes, then adds the second command to its CI in the next change.

## Trial

None yet. Two apps are asked to try the way of working by hand while this RFC is discussed, each on a real milestone:
trace the footprint, write the rules first, and note what each tool would have saved or missed. What they find goes here
before this RFC is accepted.

## Prior art

**Ratchets:**

- [Spotless](https://github.com/diffplug/spotless/blob/main/plugin-gradle/README.md#ratchet), a code formatter, has
  `ratchetFrom 'origin/main'`. Its documentation advises against comparing with a local commit, because a mistake then
  becomes the new reference as soon as it is committed. The ratchet here compares with a branch for the same reason.
- [Betterer](https://phenomnomnominal.github.io/betterer/docs/introduction) keeps a test's last result in a checked-in
  file. A better result updates the file, and a worse one fails. A contract file is that file.
- qntm, ["Ratchets in software development"](https://qntm.org/ratchet) (2021), counts the uses of a pattern that a team
  wants to remove. It also names the cost: sometimes the count has to go back up. Hence a recorded way through.
- [mypy](https://mypy.readthedocs.io/en/stable/existing_code.html) advises a team to turn on stricter options over time,
  with `--strict` as the goal.

**Recording an exception.** [gradle-revapi](https://github.com/palantir/gradle-revapi) compares a Java library's API
with its last release. An accepted break goes in a checked-in YAML file, with a `justification`, and the failure prints
the command that adds it. `accept:` in `pinky.yml` has the same shape.

**Pending.** [RSpec](https://rspec.info/features/3-13/rspec-core/pending-and-skipped-examples/pending-examples/) runs a
pending example, and fails it when it passes: "Expected pending … to fail". Here a pending rule that holds passes the
check, for the reason given under "Promoting it". Cucumber's
[`--strict-pending`](https://github.com/cucumber/cucumber-ruby/blob/v9.2.0/lib/cucumber/cli/options.rb) fails a run that
has any pending result.

**Counterexamples as tests.**
[Kani](https://model-checking.github.io/kani/reference/experimental/concrete-playback.html), a model checker for Rust,
prints a failed proof as a unit test to copy into the code.

**Impact analysis** is the usual name for looking for the consequences of a change before making it. Arnold and Bohner
proposed a way to compare its methods in 1993 ("Impact Analysis: Towards a Framework for Comparison", Conference on
Software Maintenance).

**Measurements.** The table under "The footprint" comes from the four apps at `be98474` (print farm), `95823e0` (shop),
`331cfd9` (social network) and `587e471` (to-do). The three loosened ferries and the printed test were run on Pinky at
`5723913`, with 1 sailing and up to 4 steps. The scripts are in the pull request. They are sketches, and nothing in this
RFC is built.

## Grounding

- **Lamport, *Specifying Systems*, ch. 7 ("Writing a Specification: Some Advice").** Specify the parts where a
  specification is most likely to reveal errors (§7.2), and write it while the system is being designed, even incomplete
  (§7.7). Those are steps 1 and 3. **Departure:** RFC 0007 gave up on exploring a design before it is written, because
  Pinky's specification is its code. Pending rules give part of that back: the design can be half written, and checked.
- **Lamport, the same, ch. 14 ("Be Suspicious of Success").** A property can hold because nothing happens. That is why a
  pending rule that holds isn't promoted by itself.
- **Newcombe, Rath, Zhang, Munteanu, Brooker and Deardeuff, "How Amazon Web Services Uses Formal Methods" (CACM 58(4),
  2015),** read in the authors' version of September 2014. They start from "what needs to go right?" instead of "what
  might go wrong?". One of them added a feature to an existing specification, and the model checker found a subtle bug
  in the first design. That is steps 3 and 4. **Departure:** their specification is apart from the code. Here, step 6
  can be automatic because it isn't.
- **Raza and Gardner, "Footprints in Local Reasoning" (Logical Methods in Computer Science 5(2), 2009).** The footprint
  is the part of the state that a program accesses, and it is all that a complete specification of that program needs.
  **Departure:** ours starts from the state and adds its other writers, because the question is what a change could
  break.
- **Evans, *Domain-Driven Design*, bounded contexts.** A model is only consistent inside its boundary, so that is where
  the footprint stops.
- **Meyer, "Applying 'Design by Contract'" (1992).** A new version may promise more and never less. The ratchet applies
  this to every change instead of every release. **Departure:** an app may promise less, if it says so.
- **Ousterhout, *A Philosophy of Software Design*, ch. 8.** A setting pushes a decision onto the user. The ratchet has
  none: an app uses it or doesn't, and can't choose which losses count.

## Alternatives

1. **Do nothing.** `pnk diff` would still show each loss to whoever reads it. But a report that exits with 1 for every
   new guard can't be required in CI, so nothing would make anyone read it.
2. **Make the ratchet the default behaviour of `pnk diff`.** One less option. But after an upgrade, an app wants to see
   breaking differences fail too, and the two uses would share one exit code.
3. **Fail on breaking changes too.** The ratchet would then refuse a new guard, which makes an app safer, and most
   changes would need a record. A record that everyone writes every day is one that nobody reads.
4. **Record a loss in the commit message or the pull request.** Nothing to keep in the repository. But `pnk` would
   depend on where the app is hosted, and the result couldn't be repeated on another machine.
5. **Keep the rule in the code, marked as dropped.** The reason would sit where the rule was. But the domain would then
   carry what it no longer says, for good.
6. **Plan in TLA+ or Alloy, and build in Pinky.** Both can explore a design with no code at all. But the plan and the
   code would be two models, and nothing would hold the second to the first (RFC 0007, Alternatives 4).

## Unresolved questions

1. **A guard that is gone:** is "it passes only while its rules are still proved" the right line? Or should every guard
   that is gone need a record?
2. **A rule changed under the same sentence:** should the contract file record a fingerprint of each rule's and guard's
   code, so that `diff` can say "changed, same sentence"? It would be shown and never judged. It closes the largest gap
   above to a reviewer who reads the output. It also reports a change that only rewrites the code. The maintainer leans
   towards yes, in v0.1.0 if it proves small.
3. **"Footprint":** is it clear to someone who has never seen it? `--touches` was chosen for the option because it needs
   no explanation.

## Discussion

Nothing yet. The leads' comments and the trials are summarised here.
