# #175: a time limit for every walk

**Pick: stop a walk that runs past 10 seconds from a timer thread in the same process. After such a stop the check has
no answer (exit code 2, no contract), since what the stopped code changed stays in the process. Code that holds the stop
off for 5 more seconds ends the check at once. No fork.**

## The fault

A walk runs the app's code with unknown values. Nothing limits how long one walk runs (`TimeLimit.hearing` uses
`Float::INFINITY`). The issue's rule asks `n.revision.to_s != "1"`. The walk answers yes, and the rule then loops for ever.
No real state has that value, but the walk never ends, so `pnk check` never ends. It hangs in `Assumed.gap`, called from
`Vacuity#contradictory`, and in the same way without `rescue` and before #441. Reproduced on `main` at `8a6911bb`: killed
after 20 s. Its twin that ends gives `:searched` in 0.6 s.

## What a walk costs today (the four apps, `main` at `8a6911bb`)

Walks in the parent process, without printfarm's Printers, measured with a patch that times `Exploration#follow`. The
four checks ran at the same time, so the times are high.

| App | Explorations | Walks | Longest walk |
|---|---|---|---|
| chirp | 461 | 1,511 | 0.052 s |
| tickoff | 548 | 3,317 | 0.049 s |
| storefront | 905 | 37,003 | 0.167 s |
| printfarm | 95 | 2,102 | 0.091 s |

So a limit of 10 s for one walk is 60 times the longest real one. It is 10 s and not 5 s because the stop can land in
the code's own `ensure`, and code that works for more than 5 s before it waits must keep its cleanup (`Watch::LONGEST_WAIT`,
`test_a_cleanup_after_slow_code_is_not_cut`).

## Options

**A. Each exploration in a child process, as #441 does for calls.** SIGKILL stops any code. But:
- A fork and a pipe took 4 ms (printfarm, 57 MB) to 48 ms (storefront, 320 MB) each. For storefront that is 905 × 42 ms of
  the parent's CPU, about 38 s on top of a check of 204 s (+19%). The child's copies of memory come on top.
- Paths don't pass through Marshal as they are: 135 of chirp's 461 explorations, 114 of tickoff's 548 and 53 of
  storefront's 905 hold a symbolic value or an object of the app. Every caller (`Assumed.gap`, the induction,
  `FileWalks`, `Vacuity`) would need paths that carry only what it reads.
- What a walk loads (autoload, `require`) would stay in the child, as with #441, and be loaded again by each walk.

**B. A step count on walks.** It counts nothing in `loop { }` or `while true; end`: they make no call that a hook sees.
A `:line` or `:b_call` hook on every walk would see the first, not the second, and would slow every walk.

**C. A timer thread for each exploration (the pick).** It sleeps until the running walk is 10 s old. Then it notes the
walk's failure, "it ran for more than 10 seconds", and raises `Walk::Stopped` in the walk's thread, in the same way that
Ctrl-C stops a walk (hooks off, wait until the code is out of them, raise, hooks on: #220, #312). The walk ends like one
that the prover can't follow, so the rule isn't proved and the check goes on.
- `rescue Interrupt` doesn't catch it, since `Walk::Stopped` isn't an Interrupt. After the stop every question to an
  unknown value, every wait and every 1,000th call raises it again, as for a walk that another thread ended.
- Code that rescues `Exception` and loops again without a call can still run for ever. So if the walk hasn't ended
  5 s after the stop, the check ends at once with "No answer", names the code, and says what to change. That is what a
  call with a time limit does on a Ruby without fork (#441). The check ends; only this case loses its other answers.
- Cost: one sleeping thread per exploration (905 in storefront), nothing per walk.

## Decisions

1. **No answer after a stop (round 2 of the review).** The stopped code may have changed a global or a table, and the
   walks and searches after it start from that. In the review, a walk set `$off = true` and was stopped, and another
   module's rule then read proved although the app breaks it (#398's shape, in walks). So once any walk in the check's
   own process was stopped by its clock, the check has no answer: every rule reads as checked at runtime only, no
   contract is written, and the report names the rule whose walk was stopped, with a `Next:` line. It works as a file read
   during the check does (`Proof.noting_changes`). A break that the search found still stays.
   - Why not a fork instead: a real walk takes at most 0.17 s, so a walk stopped at 10 s is code that never ends, not a busy
     machine, and the person has to change that code anyway. A fork for each exploration costs about 19% on storefront, and
     its paths don't pass through Marshal (option A). A fork for only the walk that gets stopped isn't possible: nobody
     knows beforehand which one it is.
   - A walk stopped in a child process (a call with a time limit, #441) leaves nothing behind, so it doesn't count.
2. **The search.** A rule, guard or `decide` that loops for **real** values also hangs `pnk check`, in the search
   (`Transition#play`, seen on `main`). That is not a walk, so it is left out here: a new issue.

## What people see

For the issue's rule, the check ends with exit code 2 and no answer: "No level in this report can be trusted: the code
of "the note is numbered" at app.rb:9 ran for more than 10 seconds in a walk, …", then a `Next:` line. The check takes about 10 s more for each walk that loops: 40 s in all for the issue's rule in a small app, where the
twin that ends takes 0.2 s. With `rescue Exception` the check ends with "No answer" and exit code 2 after 15 s.

## Measured

`compare-apps.sh --runs 1` at `542f6a33` against `main` at `81cbd69e`: RESULT SAME, the same levels and reasons in all
four apps. CPU: chirp 97.6 s to 95.6 s (-2%), tickoff 64.7 s both (+0%), storefront 247.2 s to 231.5 s (-6%), printfarm
4.3 s to 4.5 s (+5%). The machine was loaded (load 38 to 95), so these are noise: the change adds one sleeping thread per
exploration.

## Risks

- The stop can land in the code's `ensure`, and cut it short: a Mutex of the app may stay locked. Only code that ran for
  10 s in one walk meets it, and it used to hang the check.
- Ruby's own `Timeout` has the same limit. Only a child process avoids it (option A).
