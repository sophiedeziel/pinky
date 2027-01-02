# RFC 0038: The text of each proof, to read and to run again

- **Status:** discussion
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#
- **Amends:** RFC 0008 ("What is public": the proof text is added, and its form is provisional)
- **History:** draft 2027-01-01 · discussion 2027-01-01

## Summary

When `pnk check` passes, it writes two files for each module, beside its contract: `proofs/<module>.smt2` and
`proofs/<module>.md`. The first holds every question that Pinky asked Z3 to prove the module's rules, in SMT-LIB, the
standard language of solvers. Anyone can run it again with plain `z3`, or with another solver, and each question must
answer `unsat`. The second says in plain words why each proved rule holds: for each operation, which guards and which
limits of its input the proof needs, and which steps Pinky settled without asking Z3. Both are written from the same
walk through the code as the proof, and change nothing that the check decides. They are committed with the code, so a pull
request shows when a rule starts to rest on a different guard.

## Motivation

**Today a proof leaves nothing to read.** `pnk check` says "1 proved" and keeps nothing of how. Pinky's own docs list
Z3 and Pinky's translation of Ruby among what a proof trusts (RFC 0007, "Neither check shows"), and nobody can look
at either. Sophie asked on 2027-01-01, on issue #525, about the line "Z3, with no proof text": "I would like, for
0.1.0, to have proof text".

**Each question is already there, for a moment.** The proof follows each operation's code with unknown values, one
path at a time (RFC 0007). On each path where the rule could break, it asks Z3 whether any values take that path. This
is the question for `UseRides` in the ferry company's `Passes` (RFC 0008), as Pinky sent it on `main` at `f11011c`, with
Z3 4.15.4:

```text
(declare-const |unknown state rides_left| Int)
(declare-const |unknown input rides| Int)
(assert (not (< |unknown state rides_left| 0)))
(assert (not (< |unknown input rides| 1)))
(assert (not (< |unknown state rides_left| |unknown input rides|)))
(assert (< (- |unknown state rides_left| |unknown input rides|) 0))
(check-sat-using (then simplify solve-eqs smt))
```

Z3 answered `unsat`, and Pinky threw the text away.

**Most steps ask Z3 nothing.** A step is one operation, from one status, against one rule. Pinky settles many of them
by itself: a path where the guard refuses, or where the rule gives `true` with what the path already asked. So a file
of Z3's questions alone would leave most of the proof out. Each app's check was run with its own `pinky.yml`, with
every question to Z3 written down, on `main` at `f11011c` (a print farm without its module of printers, which takes
more than an hour). The counts of proved rules are those of `main`, so writing the questions down changed no level:

| App | Rules proved | Steps | Steps that asked Z3 | Questions of the proof | Different questions |
|---|---|---|---|---|---|
| a social network | 40 of 102 | 127 | 11 | 16 | 3 |
| a to-do app | 29 of 58 | 253 | 26 | 293 | 64 |
| a shop | 51 of 73 | 569 | 184 | 2,705 | 272 |
| a print farm, one of its two modules | 15 of 16 | 53 | 22 | 187 | 36 |
| the example of concert tickets | 4 of 5 | 14 | 4 | 4 | 4 |

## Scope

**In scope:**
- the two files that `pnk check` writes for each module, what each holds, when they are written and removed;
- what `pnk check` says about them;
- what is public of them (RFC 0008).

All of it is for v0.1.0, built in #530.

**Out of scope:**
- **The text of a search, or of a flow's postcondition.** They aren't proofs. A rule that is only searched has no proof
  text, and the `.md` file says so.
- **`pnk explain` and `pnk diff`.** Neither reads the new files. The contract file records promises, and the proof text
  changes with Pinky's translation, even when no promise changes.

**Follow up,** after v0.1.0:
- Pinky's own check asks the example apps' proof text again with a second solver, cvc5: #531.
- A proof that a checker outside Z3 checks, or an RFC that says none is worth it yet: #532. Today only Z3 checks its
  own log, and it writes none for many questions (Alternatives, 4).

## Design

### Example

The ferry company's app sells passes with prepaid rides, as `pnk new` creates it (RFC 0008's `Passes`). Its rule is "a
pass never has fewer than zero rides left". `Issue` creates a pass, with an input `rides` of at least 1. `UseRides`
has the guard "the pass has enough rides".

Someone runs the check:

```sh
bundle exec pnk check
```

It ends as it does today, with two more files to commit. This is what it will say. It isn't built yet (2027-01-01):

```text
The check passed. Created sig/pinky/passes.rbs, for type checkers and editors. Commit sig/pinky/ with your code.
Created contracts/passes.json, and the proof text proofs/passes.md and proofs/passes.smt2. Commit contracts/ and
proofs/ with your code.
```

`proofs/passes.md` says why the rule holds. The lines that each step needs are those that the trial found (What it costs):

```markdown
# Why the rules of Passes hold

Written by pnk check, from the code as it was then. Run it again with: z3 proofs/passes.smt2

## a pass never has fewer than zero rides left: proved

- Passes::Issue keeps it, because of the limit of its input: rides is at least 1
  (app/passes/operations/issue.rb:7). Question 1.
- Passes::UseRides keeps it, because of its guard "the pass has enough rides"
  (app/passes/operations/use_rides.rb:11). Question 2. It doesn't need the rule to hold before the call, nor the
  limit of its input. Of its other 4 paths, 1 starts from a state that breaks the rule already, 1 has an input below
  its limit, 1 is refused by the guard, and on 1 the rule gives true.
```

`proofs/passes.smt2` holds the two questions, each with a line that names it, and a comment above each line of the
question that says where it comes from:

```text
; The proof of the rules of Passes, written by pnk check, from the code as it was then.
; Each question must answer unsat: no values make all of its lines hold.

(reset)
(echo "1. Passes::Issue keeps ""a pass never has fewer than zero rides left"":")
(set-logic ALL)
(set-option :rlimit 5000000)
(declare-const |unknown input rides| Int)
; the limit of the input: rides is at least 1 (app/passes/operations/issue.rb:7)
(assert (not (< |unknown input rides| 1)))
; the rule is broken after the call (app/passes/aggregates/pass.rb:8)
(assert (< |unknown input rides| 0))
(check-sat)

(reset)
(echo "2. Passes::UseRides keeps ""a pass never has fewer than zero rides left"":")
(set-logic ALL)
(set-option :rlimit 5000000)
(declare-const |unknown state rides_left| Int)
(declare-const |unknown input rides| Int)
; the rule holds before the call (app/passes/aggregates/pass.rb:8), not needed
(assert (not (< |unknown state rides_left| 0)))
; the limit of the input: rides is at least 1 (app/passes/operations/use_rides.rb:7), not needed
(assert (not (< |unknown input rides| 1)))
; the guard "the pass has enough rides" (app/passes/operations/use_rides.rb:11)
(assert (not (< |unknown state rides_left| |unknown input rides|)))
; the rule is broken after the call (app/passes/aggregates/pass.rb:8)
(assert (< (- |unknown state rides_left| |unknown input rides|) 0))
(check-sat)
```

Anyone can run it again, without Ruby or Pinky. This is what Z3 4.15.4 says to the trial's file:

```text
$ z3 proofs/passes.smt2
1. Passes::Issue keeps "a pass never has fewer than zero rides left":
unsat
2. Passes::UseRides keeps "a pass never has fewer than zero rides left":
unsat
```

**What a reader learns from it:** `Issue` keeps the rule only because of `min: 1`. Someone who removes that limit gets
a failing check, with the call `Passes.issue(rides: -1)` that breaks the rule. The `.md` file said it before the change.

**The likely mistake is to run it again after a change, without `pnk check`.** The file is that of the code as it was
at the last check that passed. After someone loosens the guard of `UseRides`, `z3 proofs/passes.smt2` still says
`unsat` twice, because it still holds the old guard. Only `pnk check` follows the new code, fails, and keeps the old
files. The first line of each file says so.

*The proof text is written down while the proof asks its questions, and anyone can ask them again later.*

```mermaid
sequenceDiagram
  actor Person
  participant Pnk as pnk check
  participant App as The app's code
  participant Z3
  Person->>Pnk: pnk check
  Pnk->>App: run UseRides with unknown values
  App-->>Pnk: 5 paths, each with what it asked
  Pnk->>Z3: can any values take the path where the rule breaks?
  Z3-->>Pnk: unsat
  Pnk->>Z3: the same question, without one line at a time
  Z3-->>Pnk: which lines the answer needs
  Pnk-->>Person: proofs/passes.smt2 and proofs/passes.md
  Person->>Z3: z3 proofs/passes.smt2
  Z3-->>Person: unsat, for each question
```

### New names

| Name | Meaning | Source |
|---|---|---|
| **proof text** | The two files of a module in `proofs/`: the questions of its proofs, and why each rule holds. | Sophie's words, on #525. |
| **question** | What Pinky asks a solver: can any values make all of these lines hold? | Plain words, as RFC 0007 already uses them ("What Z3 is asked"). |
| `unsat` | A solver's answer when no values make all the lines hold. | SMT-LIB 2.6, `check-sat`. |
| **needed** | Said of a line of a question without which the answer is no longer `unsat`. | Plain words. The literature calls the needed lines an unsat core. |

### The rules

1. **`pnk check` writes both files of a module when the check passes,** in `proofs/`, named as the module's contract is
   (RFC 0022): `Passes` has `proofs/passes.smt2` and `proofs/passes.md`, and `Harbour::Crossings` has
   `proofs/harbour/crossings.smt2` and `.md`. A check that fails writes neither, and keeps the old ones, as it keeps the
   contract. `pnk check MODULE` writes that module's files. `pnk check --no-search` writes nothing (RFC 0029).
2. **A passing check of the whole app removes the files of a module that is gone,** as it removes its contract
   (RFC 0022). Only `.smt2` and `.md` files count in `proofs/`. Another file there is never removed or overwritten, and
   gives exit code 2, as in `contracts/`.
3. **The `.smt2` file holds every question that a proved rule rests on, and only those.** They are the questions of
   the steps (RFC 0007) that Z3 answered `unsat`, in the order the proof asked them. A question asked twice with the
   same text is written once, and both steps name its number. The questions of a search, of the checks for a rule that
   checks nothing, and those that found a counterexample aren't in it.
4. **Each question stands alone.** It starts with `(reset)`, an `(echo "…")` that names its number, its operation,
   its status and its rule, `(set-logic ALL)`, and Pinky's limit of work for Z3 (`:rlimit`), which other solvers
   ignore. It ends with `(check-sat)`, which every solver of SMT-LIB 2.6 reads, in place of the tactic that Pinky asks
   with (`check-sat-using`), which only Z3 reads. A tactic changes how Z3 looks for an answer, not what the answer is.
5. **A comment above each line says where it comes from:** a rule that holds before the call, a guard, a limit of the
   input, what Pinky knows of every value (such as that the length of a text is never below 0), or the rule broken
   after the call. Each names its sentence, and the file and line of the app's code that asked it. A line that isn't
   needed says so.
6. **The `.md` file has one section for each rule of the module,** in the order of the contract, with its level.
   - For a proved rule, each step has one line: the guards, the limits and the rules from before the call that it needs,
     with their files and lines, and the numbers of its questions.
   - A step that asked Z3 nothing says why, for each of its paths: a guard refused the call (its sentence), or the
     rule gave `true` with what the path had already asked (the guard or the rule that asked it), or the rule gave `true`
     whatever the values.
   - A rule that isn't proved gets one line with its level and its reason, as `pnk check` gives them. It has no proof
     text.
   - Steps and questions of one rule that need the same lines share one line, which names each step and each question.
7. **Which lines are needed: each one that the answer can't do without.** Pinky asks Z3 for its unsat core, the lines
   its answer used. Then it asks again without each of those lines in turn, in the order of the file, and leaves out
   for good each line without which the answer stays `unsat`. So each line that is left is needed: without it, the
   answer changes. Z3's core doesn't promise that: it is only some lines that are enough. In the trial, for 141 of the
   375 different questions of the four apps, Z3's core wasn't the set that leaving out one line at a time finds from
   all the lines. Starting from the core costs one question for each line of the core, not for each line of the
   question: 11,880 lines in the shop, against 867 in its cores.
8. **The same code, the same `pinky.yml`, the same build of Pinky and the same version of Z3 give the same two files,**
   on any machine, as RFC 0008 requires of the contract. They hold no time, no path of the machine and no number of
   seconds. Another version of Z3 may give another core, and so other needed lines, when several sets of lines would do.
9. **Pinky asks each question of the file once more, as the file has it,** before it writes the file. A question that
   Z3 doesn't answer `unsat` in that form, because it reached its limit of work, keeps Pinky's tactic line in place of
   `(check-sat)`, with a comment that only Z3 reads it. Any other answer is a fault in Pinky: the check has no answer,
   with exit code 2, the question's number, and a `Next:` line that says to report it.
10. **A line without which Z3 reaches its limit of work counts as needed.** So a line is left out only when the
    answer without it is still `unsat`.

### Back to the example

`UseRides` has 5 paths against the rule, in the trial. Pinky needs no question on 4 of them: on one the state breaks the
rule already, which the proof may exclude (RFC 0007); on one the input is below its limit; on one the guard refuses the
call; and on one the rule gives `true`. On the last one, the guard lets the call in, and the rule after the call is
`rides_left - rides < 0`. That is question 2 (rule 3). Left out one at a time (rule 7), the rule from before the call
and the limit `min: 1` don't change the answer, so they aren't needed. Without the guard, Z3 finds `rides_left = 0` and
`rides = 1`, so the guard is needed. That is the line of `UseRides` in the `.md` file (rule 6).

### What it proves, and what it doesn't

| What it shows a reader | What it still trusts |
|---|---|
| The questions that Pinky asked have no answer. Anyone can ask them again, with Z3 or with another solver, without Pinky. | That the questions are the right ones: Pinky's translation of Ruby, and that its paths cover every value. |
| Which guards, limits and rules each proved rule rests on, at which line. A person can check each one against the code. | That the steps that asked Z3 nothing were settled right: that is Pinky's own reasoning, and the `.md` says what it was. |
| When a rule starts to rest on a different guard, in the pull request's diff. | That the code is pure, and the store, as RFC 0007 says. |

So Pinky trusts Z3 less: its answers can be checked by anyone, and by a second solver. It trusts its own translation
as much as before, but the translation is now there to be read. In a trial, cvc5 1.5.0, a solver written apart from Z3,
answered `unsat` to each of the 4 questions of the concert-tickets example.

### What it costs

Measured with the trial's scripts on the questions of the runs of Motivation. The trial starts a new `z3` for each
question, on a machine whose load was between 40 and 160, so its times are an upper bound. In the check itself, Pinky's
questions took 7 ms each on average in the shop (3,059 questions in 21.7 s), on one `z3` that stays open.

| App | `.smt2` files | `.md` files | Lines with a reason, then grouped (rule 6) | Questions to find the needed lines | Trial's time for them | `z3` on every file again |
|---|---|---|---|---|---|---|
| a social network | 7.5 KB | 9.9 KB | 16, then 16 | 9 | 0.4 s | 3 `unsat` |
| a to-do app | 136 KB | 69 KB | 293, then 23 | 192 | 10.4 s | 65 `unsat` |
| a shop | 2.19 MB | 717 KB | 2,579, then 919 | 1,139 | 138 s | 271 `unsat`, and 1 that needs Pinky's tactic (rule 9), in 24.3 s |
| a print farm, one module | 108 KB | 31 KB | 182, then 47 | 115 | 2.5 s | 36 `unsat` |

- **In the check, finding the needed lines should cost about 8 s in the shop** (1,139 questions at 7 ms), and under
  2 s in the other apps. This is an estimate from the trial, not a measurement of a build.
- **The shop's files are large:** 2.19 MB of questions, and 717 KB of reasons before grouping, almost all of it in one
  module with 2,705 questions. The trial's `.md` file had one line for each question, so it was larger than the build's.
- **A change to Pinky's translation changes the files,** even when no promise changes. That is why they aren't in the
  contract, and why `pnk diff` doesn't read them.
- **The comments name lines of the app's code,** so moving a guard changes the file too.
- **It is more to commit and to review.** A reviewer may skip the `.smt2` file and read the `.md`.

## Contract changes

- `pnk check`: writes `proofs/<module>.smt2` and `proofs/<module>.md` when it passes, and says so — compatible: new
  files, in a new folder.
- `proofs/`: a new public place, beside `contracts/`; that each question of a `.smt2` file answers `unsat` — compatible:
  new.
- The form of the two files: provisional, as the contract file's format is (RFC 0008) — compatible.

## Rule changes

**Added:** each proved rule of a passing check comes with the questions its proof rests on, and each of them answers
`unsat` when it is asked again. No guarantee is removed or weakened.

## Migration path

None. An app runs `pnk check` and commits `proofs/`. An app that doesn't want them in its repository can ignore the
folder in `.gitignore`, and loses only the diff in its pull requests.

## Prior art

- **F\***: `--log_queries` writes "the Z3 queries in several queries-*.smt2 files"
  ([FStarC.Options.fst](https://github.com/FStarLang/FStar/blob/master/src/basic/FStarC.Options.fst), read
  2027-01-01). **Boogie** and the tools built on it, such as Dafny, have `/proverLog:<file>`, the "input for the
  theorem prover" ([CommandLineOptions.cs](https://github.com/boogie-org/boogie/blob/master/Source/ExecutionEngine/CommandLineOptions.cs),
  read 2027-01-01). Both are for debugging, and written only on request. Neither says which lines a proof needs, in
  words, nor what the tool settled without the solver.
- **Rattle** ([anthropics/rattle at `3237c14`](https://github.com/anthropics/rattle/blob/3237c14/rattle/docs/GUIDE.md#L145-L183),
  read 2027-01-01): a proof is text in `proofs/` that a person or an agent writes, and that a small checker checks.
  Pinky keeps proofs automatic: the text here is written by Pinky and read by people, not written by them.
- **Z3's proof log** (`solver.proof.log`, [proof_cmds.cpp at `z3-5.5.0`](https://github.com/Z3Prover/z3/blob/z3-5.5.0/src/cmd_context/extra_cmds/proof_cmds.cpp),
  read 2027-01-01) and **Carcara**, a checker of proofs in the Alethe form ([ufmg-smite/carcara](https://github.com/ufmg-smite/carcara),
  read 2027-01-01): see Alternatives.

## Grounding

- **Bradley and Manna, *The Calculus of Computation*, proving invariants by induction.** Each question is one case of
  the inductive step, in the form of their verification conditions: what holds before, what the step does, and the
  negated rule after. **Departure:** the book's conditions come from a whole program. Pinky's come one path at a time, so
  the files show which path each question is.
- **King, "Symbolic Execution and Program Testing", and Cadar and Sen, "Three Decades Later".** A path condition is the
  list of what a path asked. The comments of rule 5 name the place in the code of each item of that list.
- **Evans, *Domain-Driven Design*, intention-revealing interfaces and assertions.** The `.md` file says why a rule holds
  in the words the app's rules and guards already use, so a domain expert can check the reason.
- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 9 (code review).** A change is reviewed as a
  diff. Committed proof text puts a change of reason in the diff, where a reviewer looks.
- **De Moura and Bjørner, "Z3: An Efficient SMT Solver".** SMT-LIB is the common language of solvers, so the questions
  can go to another one. **Departure:** Pinky writes plain `(check-sat)` in the file, not the tactic it uses itself.

## Alternatives

1. **Do nothing.** A proof stays a level in the contract. Nothing can be checked again without Pinky, and the reason a
   rule holds stays hidden.
2. **Only the questions (the `.smt2` file).** Half the work. It leaves out every step that asked nothing, which is most of
   them in the table of Motivation, and a reader must decode SMT-LIB to see which guard matters.
3. **Only the reasons (the `.md` file).** Easy to read, but nobody can check it without Pinky.
4. **Z3's own proof, as well.** `(get-proof)` gives a proof tree, and `solver.proof.log` a log of steps (`farkas`,
   `rup`) that Z3 itself checks again. In the trial, 4.15.4 wrote a log for each question of the concert-tickets example,
   and checked each one. But the only checker of that log is Z3's own, and for 1 of the 3 different questions of the
   social network it wrote an empty log, because its simplifier settled the question before any step it logs. Isabelle
   can replay the older `(get-proof)` form, and Carcara checks proofs in the Alethe form, which cvc5 writes and Z3 doesn't.
   cvc5's Alethe proof of question 2 of concert tickets had 6 steps marked `hole` ("untranslated rewrite"), which no
   checker checks. Over the four apps, Z3 wrote an empty log for 155 of the 375 different questions (1 of 3, 55 of 64,
   76 of 272 and 23 of 36). In the shop, it made 14.5 MB of logs, and its own checker could check only part of them:
   for 113 questions it fell back to asking Z3 again, with 771 `arith` and 319 `nla` steps it couldn't check. So this
   would mean a large new tool for the part of the proof that is least in doubt. It is a follow up (#532).
5. **The reasons in the contract file, compared by `pnk diff`.** A rule that starts to rest on another guard would be a
   kind of change. But the reasons change with Pinky's translation, and a kind of change that no promise makes would
   teach apps to ignore `pnk diff`.
6. **A command that runs the questions again, such as `pnk proof check`.** Plain `z3` already does, and a reader who
   doesn't trust Pinky wouldn't trust its command either.
7. **A file that also shows that the paths cover every value:** the disjunction of the paths' conditions, as one more
   question. It answers `unsat` by the way a walk is built, so it would check only that rule of Pinky's, at the price of
   every path's conditions, which can be thousands.

## Unresolved questions

- **Commit `proofs/`, or not?** This RFC says commit it, for the diff. In the shop it is 2.19 MB of questions and
  717 KB of reasons in the trial, less once grouped. An app that finds it too much can ignore the folder in
  `.gitignore`, and nothing else changes.

## Discussion

None yet.
