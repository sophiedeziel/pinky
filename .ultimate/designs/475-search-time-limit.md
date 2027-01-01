# #475: a time limit for the search's calls

**Pick: give each call that the search makes a 10 second clock in the same process, as #474 gives a walk. A stop ends the
check with no answer (exit 2), and names the call and the run that leads to it. No fork for each call: it costs 3 to 11
times the CPU.** A guard around endless code then gets no answer. Decision 2 says how a second step would keep that answer.

## The fault

The search (`Search#accepted`, `#flow_change`, `#seed`, and `Transition#play` under them) runs the app's guards, `decide`,
`evolve` and rules with real values, and nothing limits how long one call runs. A rule, guard or `decide` that loops for
ever for a real value hangs `pnk check`. #441 gives a time limit only to calls made without a guard in the prover. #474
gives one only to walks.

The search makes two kinds of call:
- **Real calls.** A call with the guards on, a flow step, and the seeding of a state's store. A loop here is a real bug: production would hang on that input.
- **Calls without a guard.** When a guard refuses, the search plays the call again with every guard saying yes, to check that the refusal protects a rule (`Search#judge`, and `#kept` for a flow). The guard keeps these values out. So a loop here is in code that production never runs. Ordinary example: a guard keeps `n >= 0`, and `decide` runs `until n == 0; n -= 1; end`. The search tries `n = -1` by default.

## Measured

A throwaway prototype, not in this commit, timed every call of the search. It also ran each call in a fork, or with a
`TracePoint(:line, :b_call)` as a step counter. I ran `compare-apps.sh --runs 1` against `main` at `6641d67`, with each
app's own `pinky.yml` and printfarm's Printers left out. All three modes gave RESULT SAME. The load was 56 to 115, so the
CPU numbers are rough.

| App | Real calls | Calls without a guard | Longest call | Fork per call | Step counter | Most steps in one call |
|---|---|---|---|---|---|---|
| chirp | 118,498 | 21,950 | 0.12 s | 95.6 → 912.7 s (+855%) | +15% | 5,980 |
| tickoff | 107,672 | 37,950 | 0.11 s | 66.2 → 787.3 s (+1089%) | +20% | 9,387 |
| storefront | 32,514 | 1,959 | 0.11 s | 241.4 → 833.2 s (+245%) | +5% | 4,872 |
| printfarm | 1,695 | 1,024 | 0.03 s | 4.4 → 13.0 s (+195%) | +9% | 2,657 |

- The timing alone cost +0 to +2%, which is noise.
- The longest call was 0.12 s. No call took more than 1 s. So a 10 s limit stops no call in the four apps: it is 83 times the longest call, on a loaded machine.
- One fork took 1.7 ms (printfarm, 52 MB) to 42.4 ms (storefront, 410 MB) of the parent's CPU. The fork numbers are a lower bound. The flow calls and the seeding forked an empty child and then ran in the parent, because what they change doesn't cross a pipe as it is.
- Marshal couldn't write the answer of many calls without a guard: 21,930 of 21,950 in chirp, 32,310 of 37,950 in tickoff, 889 of 1,959 in storefront and 712 of 1,024 in printfarm. It couldn't write a whole `Search::Result` in any app either (a Proc), so running the whole search in one child would need a format of its own.

## The options

| | What it does | Cost | Ordinary code it still misses |
|---|---|---|---|
| **A. A child process per call** (#441) | fork, run the call, SIGKILL at the deadline | **+195% to +1089% CPU**, and more for flows | nothing in Ruby's memory. It still misses files, a database and other processes, as every option does |
| **B. A clock in the parent** (#474), with no answer after a stop (the pick) | one clock thread per search. It raises in the call 10 s after the call started. If the code is still running 5 s later, the check ends at once | noise (+0 to +2%). **0 stops** in the four apps | a C call that never lets Ruby in. A guard around endless code gets no answer |
| **C. A step counter** | raise after N `:line` and `:b_call` events in one call | +5% to +20% | `while true; x += 1; end` on one line, `sleep`, `Queue#pop`, and a long C call. These ran past 3 s under a counter in a test on Ruby 3.4.4. So it can't stand alone. It would make a stop the same on every machine |

With B, what the stopped code changed stays in the process. It can't make the check pass, because there is no answer.

## Why B

- It meets the issue: no app code can hang the search, and nothing the stopped code leaves behind can make the check pass.
- It is #474's machinery, with one clock for each search instead of one for each exploration. So the walk and the search stop code, and report it, in one way.
- For a real call a stop is a real bug, so giving no answer loses nothing that the app could have had.
- **It differs from the issue's text**, which says that the check goes on. The check can go on only in a fresh process: A, or the rerun in decision 2b. #474's review chose no answer for the same reason.

## What people see

"No answer: the app's code at app/…/order.rb:46 ran for more than 10 seconds in the search, in this run: … A very busy
machine can cause this too. Then run the check again when the machine is less busy.
Next: make that code end for every value that reaches it." The check ends with exit code 2 and writes no contract. The
walk's message (#474) gets the same sentence about a busy machine.

## Decisions

1. **A setting in `pinky.yml` for the limit** (chirp's review of #474), for the walk and the search at once:
   a. **no setting. The limit stays 10 s, because the longest real call is 0.12 s (my pick)**
   b. a setting, with an RFC (RFC 0012 owns the settings)
2. **A guard around endless code** (a call without a guard that is stopped):
   a. **no answer, as with B, and a new issue for the second step (my pick).** No app meets this today.
   b. in the same issue: collect the calls without a guard during the search. Then play them at its end in one forked child, which sends back only the indexes of the unjustified refusals. After a stop, a new child goes on from the next call, and the stopped one counts as justified. The cost is one fork per search, 2 to 42 ms. Its risk: a flow's `kept` needs the state's store, which the child would have to seed again.
3. **The message's sentence about a busy machine** (chirp's review of #474):
   a. **in both messages (my pick)**
   b. left out

## Risks

- The stop can land in the code's own `ensure`, as with #474 and Ruby's `Timeout`. Only code that ran for 10 s meets it.
- `found` plays a finding's run again in plain Ruby. A stop ends the check first, so it never plays a run that loops.
- Simplest version: about 40 lines, through #474's `TimeLimit` stop. The test is the issue's loop in a rule, a guard and `decide`, with its twin that ends, each `pnk check` in its own process.
