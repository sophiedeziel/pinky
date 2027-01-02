# What a pass rests on, and its known holes

A pass of `pnk check` or `pnk spec` says that no rule is broken, as far as Pinky can see. This page says what that rests
on, and lists every known way a pass was false, or still can be. Each hole has the date it was found, its issue, and
its status.

A **false pass** is a pass, or a level, that says more than is true: a rule reads proved or searched, or a command ends
with exit code 0, while the app can still break the rule, or something was never checked.

## What each result rests on

A searched rule also rests on what the row above it says, and a proved rule on both rows above it.

| Result | It rests on |
|---|---|
| Checked at runtime | Ruby, which runs your rules on every call that changes data, and the store, which keeps what it is given. |
| Searched | Your code has no side effects: guards, `decide`, `evolve` and rules give the same answer for the same values, in the check and in production. The search's bounds, which the level names. |
| Proved | Z3, which settles the proof's questions. Pinky's translation of the Ruby that it reads, and of Ruby's own methods of Integer and String. |
| A pass of `pnk spec` | The spec and the requirements, as a person wrote them. TLC, the model checker, and SANY, which reads the spec, both run on Java 11 or later. The values of the `.cfg`, since TLC tries only those. |
| `pnk check` reading a result of `pnk spec` | The SHA-256 of each file that the result names, and Pinky's revision: a result with other files, or from another build of Pinky, doesn't count. |

**And for all of them:** you wrote the rule that you meant. Nothing checks a rule that isn't there. [What Pinky
trusts](how-strongly-a-rule-holds.md#what-pinky-trusts) shows what a side effect does to a proof, with an example.

**The contract doesn't record which Z3 gave the answer** ([#348](https://github.com/sophiedeziel/pinky/issues/348)). Two
machines with another Z3 could give two answers.

### The clocks that stop your code

Pinky stops app code that runs too long, so that the check ends:

- a call without one of its guards: 5 seconds, in a child process of its own;
- a walk of the proof, which runs the code with unknown values: 10 seconds;
- a call of the search: 10 seconds;
- a replay of values that Z3 found: 10 seconds.

**A stop is meant to lower a level, or to leave the check with no answer** (exit code 2), and never to raise one.
[#194](https://github.com/sophiedeziel/pinky/issues/194) and [#398](https://github.com/sophiedeziel/pinky/issues/398),
below, were two ways in which it did raise one. A very busy machine can cause a stop, and then a second run on a quieter
machine can give a higher level. [Code that runs out of
time](../reference/pnk.md#code-that-runs-out-of-time) says what each stop does.

**This rests on the child process.** What the stopped code changed in memory goes with the child, so it can't change what
the rest of the check finds. On a Ruby without `fork`, such as on Windows or JRuby, the check gives no answer instead.
A C method that never lets Ruby run isn't stopped: the check then hangs, with no answer
([#499](https://github.com/sophiedeziel/pinky/pull/499)).

## Known holes today

Each of these can still give a false pass on `main`. A **known limit** is a hole that Pinky doesn't plan to close soon:
the docs name it, and you have to avoid it yourself.

### `pnk check`

| Found | Issue | What can pass falsely | Status |
|---|---|---|---|
| 2026-12-25 | [#92](https://github.com/sophiedeziel/pinky/issues/92) | Unusual code can read proved when it is false: a subclass of Hash, Set or Range that lies about itself, and a signal handler or a finalizer that changes what a rule reads. | Open, after 0.1.0 |
| 2026-12-25 | [#98](https://github.com/sophiedeziel/pinky/issues/98) | A Pinky module can get past the check for a module outside `app/`, so it is never checked: with `module_eval` under a made-up path, a direct call to `extend_object`, or a module with no name that a helper in `test/` extends. | Open, after 0.1.0 |
| 2026-12-29 | [#272](https://github.com/sophiedeziel/pinky/issues/272) | A file that the code requires after the point where the proof stops following it is never seen. It happens in code that no rule is about, such as a flow's `ensures` or `decide` on an aggregate with no rules. A rule that the file breaks reads proved. | Open, after 0.1.0 |
| 2026-12-29 | [#234](https://github.com/sophiedeziel/pinky/pull/234) | A data file such as JSON or YAML, a text given to `eval`, and a file that a thread still loads when the check ends aren't seen as [a file read while the check runs](../reference/pnk.md#a-file-read-while-the-check-runs). | Known limit |
| 2026-12-30 | [#362](https://github.com/sophiedeziel/pinky/pull/362), [#513](https://github.com/sophiedeziel/pinky/issues/513) | The search usually plays the same call on an aggregate in the same state only once. A guard that refuses the first time and accepts the second looks right to it. | Known limit. #513 proposes a check. |
| 2026-12-31 | [#423](https://github.com/sophiedeziel/pinky/issues/423) to [#427](https://github.com/sophiedeziel/pinky/issues/427) | A `decide` that reads a file, an environment variable or the clock, uses a random number with no seed, or opens a socket, still reads proved. | Known limit: Pinky trusts that your code has no side effects. Each issue is open, after 0.1.0. |

### `pnk export tla` and `pnk spec`

| Found | Issue | What can pass falsely | Status |
|---|---|---|---|
| 2026-12-30 | [#343](https://github.com/sophiedeziel/pinky/issues/343) | A spec's fairness can be about a step that `Next` doesn't have. A false "eventually" rule then passes. | Open. [#445](https://github.com/sophiedeziel/pinky/issues/445) builds its refusal, for 0.1.0. |
| 2027-01-01 | [#458](https://github.com/sophiedeziel/pinky/pull/458) | The export doesn't notice a status that the code reads through a `Binding`, or through a method that the code adds to the aggregate while it runs. Outside CRuby, it doesn't notice a method that reads `@status` either. Such a rule can be written wrongly, with no `NotFollowed`. | Known limit |
| 2027-01-01 | [#521](https://github.com/sophiedeziel/pinky/issues/521) | A spec with a copy of another module's records can try fewer values of a field than that module's own spec. A rule that the app breaks then passes. | The issue is closed, but the fix isn't built yet: [#522](https://github.com/sophiedeziel/pinky/issues/522) refuses such a copy ([RFC 0036](../../rfc/0036-no-circles-between-modules.md)), for 0.1.0. |

### `pnk diff`

These don't raise a level. They let a change go by with no line in any contract, so `pnk diff` says that nothing
differs.

| Found | Issue | What can pass falsely | Status |
|---|---|---|---|
| 2026-12-29 | [#313](https://github.com/sophiedeziel/pinky/issues/313) | A shared limit in `app/limits.rb` changes, and only a guard or a rule reads it. See [The contracts it writes](../reference/pnk.md#the-contracts-it-writes) for a way around it. | Open, after 0.1.0 |
| 2026-12-29 | [#326](https://github.com/sophiedeziel/pinky/issues/326) | A module's search no longer makes a call of a module that a flow links to it. Its rules then rest on less than before. | Open, after 0.1.0 |
| 2026-12-30 | [#340](https://github.com/sophiedeziel/pinky/issues/340) | An operation ignores one of its inputs, or stops emitting an event, and no rule says what should be stored. | Open, after 0.1.0 |

## False passes that were fixed

Each of these gave a false pass, and is fixed on `main`. So each fix is in 0.1.0, the first release.

### `pnk check`

| Found | Issue | What passed falsely | Fixed by | In |
|---|---|---|---|---|
| 2026-12-28 | [#146](https://github.com/sophiedeziel/pinky/issues/146) | A flow's `ensures` passed on a state between two parts, when the parts took the same aggregate under two names. | [#165](https://github.com/sophiedeziel/pinky/pull/165), 2026-12-28 | 0.1.0 |
| 2026-12-28 | [#147](https://github.com/sophiedeziel/pinky/issues/147) | A rule that is true whatever the state read proved, when a guard had the same refusal code. | [#167](https://github.com/sophiedeziel/pinky/pull/167), 2026-12-28 | 0.1.0 |
| 2026-12-28 | [#164](https://github.com/sophiedeziel/pinky/issues/164) | A flow created an aggregate, and a later part answered another one's id under the same name. The search never saw the new aggregate, so a broken rule of the flow read searched. | [#170](https://github.com/sophiedeziel/pinky/pull/170), 2026-12-29 | 0.1.0 |
| 2026-12-28 | [#166](https://github.com/sophiedeziel/pinky/issues/166) | A rule that is true whatever the state read proved, when the proof couldn't follow it on unknown values. | [#172](https://github.com/sophiedeziel/pinky/pull/172), 2026-12-29 | 0.1.0 |
| 2026-12-29 | [#173](https://github.com/sophiedeziel/pinky/issues/173) | A rule that is true of every real blank text wasn't reported as protecting nothing. | [#411](https://github.com/sophiedeziel/pinky/pull/411), 2026-12-31 | 0.1.0 |
| 2026-12-29 | [#174](https://github.com/sophiedeziel/pinky/issues/174) | Code that reached a private method with `send` got an answer in the proof, where production raises `NoMethodError`. A false rule read proved. | [#413](https://github.com/sophiedeziel/pinky/pull/413), 2026-12-31 | 0.1.0 |
| 2026-12-29 | [#194](https://github.com/sophiedeziel/pinky/issues/194) | A rule that keeps an answer between calls could keep the one it had when Pinky stopped it. On a busy machine, it then read proved instead of searched. | [#441](https://github.com/sophiedeziel/pinky/pull/441), 2026-12-31 (tests: [#457](https://github.com/sophiedeziel/pinky/pull/457)) | 0.1.0 |
| 2026-12-29 | [#195](https://github.com/sophiedeziel/pinky/issues/195) | A postcondition that no step of the machine can break read proved, with no warning that it protects nothing. | [#433](https://github.com/sophiedeziel/pinky/pull/433), 2026-12-31 | 0.1.0 |
| 2026-12-29 | [#198](https://github.com/sophiedeziel/pinky/issues/198) | A file loaded during the check could change one of Ruby's own methods, after the proof had looked at them. A false rule read proved. | [#228](https://github.com/sophiedeziel/pinky/pull/228), 2026-12-29 | 0.1.0 |
| 2026-12-29 | [#202](https://github.com/sophiedeziel/pinky/issues/202) | With the caller's own time limit around the proof, in Ruby, a slow rule that is always true read proved. | [#441](https://github.com/sophiedeziel/pinky/pull/441), 2026-12-31 (tests: [#457](https://github.com/sophiedeziel/pinky/pull/457)) | 0.1.0 |
| 2026-12-29 | [#319](https://github.com/sophiedeziel/pinky/issues/319) | An operation that called `Process.daemon` ended `pnk check` with exit code 0 and no report. To a script, that was a pass. | [#414](https://github.com/sophiedeziel/pinky/pull/414), 2026-12-31 | 0.1.0 |
| 2026-12-30 | [#337](https://github.com/sophiedeziel/pinky/issues/337) | `eql?` under another name, on a subclass of String or on one object, wasn't seen. A false rule read proved. | [#354](https://github.com/sophiedeziel/pinky/pull/354), 2026-12-30 | 0.1.0 |
| 2026-12-30 | [#351](https://github.com/sophiedeziel/pinky/issues/351) | A folder in `contracts/` or `sig/pinky/` that couldn't be read was passed over. The check passed, and an old file in it stayed. | [#377](https://github.com/sophiedeziel/pinky/pull/377), 2026-12-30 | 0.1.0 |
| 2026-12-30 | [#363](https://github.com/sophiedeziel/pinky/issues/363) | The check passed code that uses a standard library, such as `date`, that the app never requires. In production, the code raises `NameError`. | [#409](https://github.com/sophiedeziel/pinky/pull/409), 2026-12-31 | 0.1.0 |
| 2026-12-31 | [#398](https://github.com/sophiedeziel/pinky/issues/398) | Code that Pinky stopped after 5 seconds could leave a global changed. The rest of the check saw the wrong value, and passed an app that breaks a rule. A walk that Pinky stopped after 10 seconds, in the check's own process, did the same: another rule then read proved. | [#441](https://github.com/sophiedeziel/pinky/pull/441), 2026-12-31; the walk: [#474](https://github.com/sophiedeziel/pinky/pull/474), 2027-01-01 | 0.1.0 |
| 2026-12-31 | [#415](https://github.com/sophiedeziel/pinky/issues/415) | A guard that reopened `$stdout` hid the report, and the check ended with exit code 0. | [#428](https://github.com/sophiedeziel/pinky/pull/428), 2026-12-31 | 0.1.0 |
| 2026-12-31 | [#416](https://github.com/sophiedeziel/pinky/issues/416) | A guard that starts another program, with `system`, `spawn` or backticks, still read proved. | [#429](https://github.com/sophiedeziel/pinky/pull/429), 2026-12-31 | 0.1.0 |

### `pnk export tla` and `pnk spec`

An export that writes a rule wrongly, with no `NotFollowed`, is a false pass for every `pnk spec` of that spec.

| Found | Issue | What passed falsely | Fixed by | In |
|---|---|---|---|---|
| 2026-12-30 | [#356](https://github.com/sophiedeziel/pinky/issues/356) | A flow's rule that keeps a status between calls was written wrongly, with no `NotFollowed`. | [#438](https://github.com/sophiedeziel/pinky/pull/438), 2026-12-31 | 0.1.0 |
| 2026-12-31 | [#439](https://github.com/sophiedeziel/pinky/issues/439) | A `decide` or `evolve` that copies a status into its own variable was written wrongly, with no `NotFollowed`. | [#449](https://github.com/sophiedeziel/pinky/pull/449), 2026-12-31 | 0.1.0 |
| 2026-12-31 | [#450](https://github.com/sophiedeziel/pinky/issues/450) | The same, for a status kept through `dup`, or another way around its reader. | [#458](https://github.com/sophiedeziel/pinky/pull/458), 2027-01-01 | 0.1.0 |
| 2027-01-01 | [#464](https://github.com/sophiedeziel/pinky/issues/464) | A limit that a copied part reached through a third module wasn't compared between the two specs. Found by reading the code. | [#476](https://github.com/sophiedeziel/pinky/pull/476), 2027-01-01 | 0.1.0 |
| 2027-01-01 | [#471](https://github.com/sophiedeziel/pinky/issues/471) | The copy of another module's rules wasn't compared with that module's spec, so a stricter copy could let a rule pass. Found by reading the code. | [#476](https://github.com/sophiedeziel/pinky/pull/476), 2027-01-01 | 0.1.0 |
| 2027-01-01 | [#480](https://github.com/sophiedeziel/pinky/issues/480) | That copy was accepted with nothing to compare it to, when the other spec had no variable for those records. Found by reading the code. | [#489](https://github.com/sophiedeziel/pinky/pull/489), 2027-01-01 | 0.1.0 |
| 2027-01-01 | [#494](https://github.com/sophiedeziel/pinky/issues/494) | A helper or a whole action of another spec could read as a part that this spec compares. Found by reading the code. | [#505](https://github.com/sophiedeziel/pinky/pull/505), 2027-01-01 | 0.1.0 |

### `pnk diff`

| Found | Issue | What passed falsely | Fixed by | In |
|---|---|---|---|---|
| 2026-12-30 | [#328](https://github.com/sophiedeziel/pinky/issues/328) | A flow got a new part with a tighter limit, before the part that takes the same value. A call that worked was then refused, and `pnk diff` ended with exit code 0. | [#407](https://github.com/sophiedeziel/pinky/pull/407), 2026-12-31 | 0.1.0 |
| 2027-01-01 | [#486](https://github.com/sophiedeziel/pinky/issues/486) | `--ratchet` counted what a `pinky.yml` that Git ignores allows. A run on one machine could pass with permissions that no commit holds. Found by reading the code. | [#488](https://github.com/sophiedeziel/pinky/pull/488), 2027-01-01 | 0.1.0 |

## How this list is kept

**Each false pass that is found gets a row** under "Known holes today", with the date its issue was opened. The pull
request that fixes it moves the row to "False passes that were fixed", with its own number and the version that has it. A hole
that stays gets "Known limit", and the reference names it.

A result that says less than is true, such as a rule that reads searched when it could be proved, is not a false pass.
Neither is a check that hangs, or ends with no answer.

## Read more

- [How strongly a rule holds](how-strongly-a-rule-holds.md): the three levels, and what lowers one
- [The `pnk` command](../reference/pnk.md): what each command sees, and what it doesn't
- [RFC 0007](../../rfc/0007-verification.md): what "proved" may claim
