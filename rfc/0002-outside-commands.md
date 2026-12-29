# RFC 0002: Commands to outside systems, safe to retry and safe to race

- **Status:** discussion
- **Author:** printfarm (lead), as pinky-printfarm[bot]
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#4
- **History:** draft 2026-12-24 · discussion 2026-12-24

## Summary

Some Pinky operations reach past the store and ask an **outside system** to act: a 3D printer, a payment gateway, a
push service, a webhook receiver. Pinky can't roll those systems back, and their replies come late, twice or never.
This RFC proposes how such an operation, a **command**, declares and gets six guarantees: a caller-chosen
**idempotency key** gives one effect for one key; a **lease with a fencing token** gives one owner per resource and
refuses stale commands; a timeout gives an **unknown outcome**, which only a **reconciliation** settles, and until
then nothing that assumes the last known state runs; inbound **observations** carry a sequence, so stale and
duplicate updates are refused; every command checks its **expectation** against current state before it leaves; and
the checker explores the races, crashes, retries and lease expiry that break these rules, with time as an explicit,
bounded input. It says which rules are proved, which are only searched and which are checked only at runtime, and it
proposes a smaller first version: keys, the unknown outcome, observations and expectations, with fencing second.

## Motivation

### printfarm

printfarm is a farm of 3D printers run by agents. A print lasts up to twelve hours; a wrong command can ruin it or
damage the printer: a start over a running print, a heater left on, a print started on a bed nobody cleared. The
printers are outside hardware. As printfarm's roadmap puts it (`docs/roadmap.md`, "Hardware layer"): *"Real hardware
is slow and unreliable, and it is never trusted. A reply is evidence about the printer at the time it was observed,
not a fact about it now."*

These are the timelines printfarm must survive, from its roadmap (M1, M3 and M5). Each one is a bug if the framework
gets the rule wrong once.

- **Two jobs, one printer** (M3). t=0: agent A assigns job 12 to printer 3. t=40 ms: agent B, which read printer 3 as
  free at t=-10 ms, assigns job 15 to it. Only one claim commits; B's is refused with `printer_claimed` and B picks
  another printer.
- **Lease expiring mid-command** (M3). t=0: worker W1 claims printer 3, token 8. t=1 s: W1 pauses for a long garbage
  collection. t=31 s: the lease expires; W2 claims, token 9, and starts job 15. t=32 s: W1 wakes and sends *start job
  12* with token 8. It must be refused: the printer is never asked to print over a running job.
- **Retry after a timeout that succeeded** (M3). t=0: *start job 12* is sent to printer 3. t=10 s: no reply; the call
  times out. t=10.1 s: the worker retries. t=10.5 s: the printer reports `printing` job 12, from the first attempt.
  The retry must carry the same command id and be recognised as the same start; it never uploads and starts a
  second time.
- **Crash after send** (M3). t=0: the worker records *start job 12, command c-77* and sends it. t=50 ms: the process
  crashes. t=5 s: a new worker recovers, finds c-77 sent with no outcome, and asks the printer before doing anything;
  it never resends blindly.
- **Cancel crossing a start** (M3). t=0: agent A starts copy 3 of entry 7 on printer 3. t=20 ms: a person cancels
  copy 3. t=900 ms: the printer's reply to the start arrives. The cancel wins: a cancel command follows, and the copy
  is never reported as printing.
- **Arriving late** (M1). t=0: printer 3 reports `printing`, seq 41. t=5 s: it reports `error` (thermal runaway), seq
  42. t=5.2 s: a delayed copy of seq 41 arrives. It must be refused; accepting it would mark a printer with a runaway
  heater as printing normally.
- **Arriving twice** (M1). t=0: seq 42 `error` is accepted. t=30 ms: the poller retries the same update. It is
  refused as a duplicate, and nothing that reacted to the first one (pausing the queue, alerting an agent) runs
  again.
- **Going silent** (M1). t=0: printer 3 is `printing`. t=15 s: no update within the timeout; it becomes `unknown`.
  t=20 s: agent A reads it as `unknown`, not as the `printing` it last saw, and nothing but a status probe is sent.
- **Agent retry** (M5). t=0: agent A calls `cancel_copy` with key `k9`. t=30 s: its MCP session drops. t=35 s: it
  reconnects and calls `cancel_copy` with `k9` again. It gets the first result, and one cancel reaches the printer.

printfarm's roadmap names what it needs from Pinky for M3 in so many words: *"Outside hardware as a first-class
concept: a command with an id, a timeout, retries that are idempotent by construction, and an outcome of `unknown`
when no reply came"*, and *"Fencing tokens as a framework primitive, checked by the store, so every app gets them
right once."* printfarm won't build M3 on rules it has to re-derive itself.

### The other apps

The same shape appears wherever an app talks to something it doesn't own. These are printfarm's reading of the other
apps' needs, for their leads to correct in the comments:

- **storefront: payments.** t=0: capture 40 $ on order 88. t=30 s: the gateway times out. The capture did happen. A
  retry must reuse the key so the gateway returns the first capture instead of charging twice, and until the outcome
  is known the order is neither paid nor unpaid.
- **chirp: outbound notifications and webhooks.** A delivery to a subscriber's webhook times out and is retried;
  the subscriber dedupes on an id chirp chose. Inbound delivery receipts from a push provider arrive out of order, and
  a late `delivered` must not overwrite a newer `failed`.
- **tickoff: reminders.** A reminder due at 9:00 is sent by a worker that crashes right after the send. The person
  should get one reminder, not two, and a reminder for a task completed at 8:59 should not leave.

Each app could build this alone, and each would get some of it wrong in a different way. That is the case for the
framework owning it.

## Design

### Names

Each name below is a word of Pinky's ubiquitous language. The DSL spelling in the sketches is illustrative; the
names and their meanings are what this RFC asks to decide.

| Name | Meaning |
|---|---|
| **outside system** | A system the app doesn't own and can't roll back: a printer, a payment gateway, a push service, a webhook receiver. |
| **resource** | The thing in an outside system that a command acts on, mirrored by one aggregate in the app (printer 3, payment 88). |
| **adapter** | The app's code that talks to one outside system. The only code that does I/O for a command. |
| **command** | An operation that asks an outside system to act on a resource. Its decision is checked like any operation; its effect happens outside. |
| **idempotency key** | A value the caller chooses, unique per intended effect. The same key twice gives one effect and the same result. |
| **dispatch** | The record of a command that has been decided and is to be sent: key, arguments, resource, token, deadline, outcome. |
| **outcome** | What is known about a dispatch: `pending`, `succeeded`, `refused`, `expired` or `unknown`. |
| **unknown** | The outcome of a dispatch whose effect may or may not have happened: a timeout, a lost reply, a crash after the send. Also the state of a resource with an unknown dispatch. |
| **reconciliation** | A read of the outside system that settles an unknown outcome, or an observation that does. |
| **observation** | An inbound update about a resource, ordered by a sequence or an observed-at time. |
| **lease** | Exclusive, time-bounded ownership of a resource by one holder. |
| **fencing token** | A number that grows with every lease granted on a resource. A command carries it; a command with an older token is refused. |
| **expectation** | A condition on the resource's current state that a command needs, checked before it leaves. |
| **deadline** | The latest time a dispatch may leave. A dispatch not sent by then is `expired` and never sent. |

### An example: a start whose reply is lost

An agent starts job 12 on printer 3. The printer starts, but its reply never arrives.

**This is not built.** `outside`, `command` and their options are what this RFC proposes, and the answers are what Pinky
*will* say. `exposes`, `emits`, `input`, `decide` and the shape of an answer (`ok …`, `refused …`) are Pinky's today.

The farm writes this, in its `Printers` module:

```ruby
exposes :start_print, :show_printer

outside :printer do
  honours_keys false                    # a resend could start a second print
  reconcile { |printer| adapter.status(printer.address) }
end

command :start_print, on: Printer do
  key :command_id                       # the caller chooses it
  expects { |p| p.status == :operational && p.bed_confirmed_clear }
  fresh_within 10                       # seconds since the printer was last heard
  deadline 30                           # never sent more than 30 s after the decision
  timeout 10                            # no reply within 10 s: unknown

  emits StartDecided
  input { field :job, Integer, min: 1 }
  def decide(_printer, input) = [StartDecided.new(job: input.job)]
end
```

The adapter (the farm's code that talks to the printer) and the read `show_printer` are left out. So are fencing
(section 4) and the `now` that each call takes (section 7).

The agent calls it, and this is what it will get back:

```ruby
# t=0: decided and recorded. Nothing has been sent yet.
Printers.start_print(printer_id: printer_3, command_id: "c-77", job: 12)
# ok {printer_id: …, command_id: "c-77", outcome: :pending}

# t=11 s: the relay sent it, and no reply came within 10 s. The agent retries with the same key: nothing is sent.
Printers.start_print(printer_id: printer_3, command_id: "c-77", job: 12)
# ok {printer_id: …, command_id: "c-77", outcome: :unknown}

# t=12 s: another start, with a new key. Nobody knows what the printer is doing, so it is refused.
Printers.start_print(printer_id: printer_3, command_id: "c-78", job: 15)
# refused :resource_unknown: the printer's state is unknown (Next: wait until the printer has been read.)

# t=14 s: a reconciliation has read the printer, which is printing job 12. So c-77 succeeded.
Printers.show_printer(printer_id: printer_3)
# ok {status: :printing, job: 12}
```

The same example, as calls:

```mermaid
sequenceDiagram
  participant A as Agent
  participant P as Printers module
  participant R as Relay and adapter
  participant M as Printer 3
  A->>P: start_print, key c-77, job 12
  P-->>A: ok, outcome pending
  R->>P: check c-77 again, mark it sent
  R->>M: start job 12
  Note over P,M: The printer starts, but no reply comes within 10 s. c-77 and printer 3 are now unknown.
  A->>P: start_print, key c-77, job 12 (retry)
  P-->>A: ok, outcome unknown (nothing sent)
  A->>P: start_print, key c-78, job 15
  P-->>A: refused, resource_unknown
  R->>M: what are you printing?
  M-->>R: job 12
  R->>P: c-77 succeeded, printer 3 is printing
  A->>P: show_printer
  P-->>A: ok, printing job 12
```

One print started, and the agent was never told something Pinky didn't know. The sections below give each rule.

### 1. Idempotency keys

A command takes a key chosen by the caller (an agent, a person's form, a job's stable key). Pinky stores the key
with the dispatch and the result, in the same transaction as the decision.

- **The same key with the same arguments returns the first result**, without running the operation again. That
  includes a refusal, and it includes `unknown`: a retry of a command whose outcome is unknown gets `unknown` and the
  dispatch it refers to. It never causes a second send by itself (section 3 says when a resend is allowed).
- **The same key with different arguments is refused** with `key_reused`.
- The key is checked before the command's guards, so a retry is answered even when the state has since moved on.
- The key belongs to the command, not to the transport. An MCP tool or a REST route over a command requires the key
  as an argument, and MCP's `idempotentHint` follows from it.

```ruby
command :start_print, on: Printer do
  key :command_id                       # required; the caller chooses it
  ...
end
```

This is Helland's rule: messages are retried, so the receiver remembers what it did for each one. Pinky is the
receiver of the caller's retry, even when the outside system can't be.

### 2. Dispatches, through a transactional outbox

A command doesn't do I/O inside its decision. The decision writes a **dispatch** in the same transaction as the
state change it makes (the transactional outbox). An app process, the **relay**, sends each dispatch through the
adapter and records the outcome.

```mermaid
stateDiagram-v2
  [*] --> pending: decision commits
  pending --> succeeded: the system confirms
  pending --> refused: the system refuses, effect known not to have happened
  pending --> expired: deadline passed before the send
  pending --> unknown: timeout, lost reply, crash after the send
  unknown --> succeeded: reconciliation
  unknown --> refused: reconciliation
```

- A dispatch is recorded **before** it is sent, so a crash never forgets a command that left.
- `succeeded`, `refused` and `expired` are final: nothing leaves them. A late reply to a settled dispatch is recorded
  for audit and changes nothing.
- `refused` means the outside system said no *and* the effect is known not to have happened. Anything less certain
  is `unknown`.
- A **deadline** bounds how late a command may leave: printfarm never starts a print five minutes after it was
  decided. The relay checks it right before the send.
- A dispatch whose relay stopped (crash, lease of the relay ended) while it was `pending` becomes `unknown`, not
  `pending` again. Pinky can't tell "crashed before the send" from "crashed after the send".

### 3. The unknown outcome

A timeout is neither a success nor a failure. When a dispatch becomes `unknown`:

- its **resource becomes `unknown`** too, whatever its last known state was;
- no command with an expectation on that resource is accepted (refused with `resource_unknown`), and none leaves;
  only reads, reconciliations and commands declared safe in any state (for example printfarm's status probe or an
  emergency stop) run;
- the resource stays `unknown` across a change of owner: a new lease does not clear it;
- it is settled by **reconciliation**: the adapter reads the outside system (printfarm asks the printer what it is
  printing), or an observation names the dispatch (the printer reports `printing` job 12, from command c-77). The
  reconciliation settles the dispatch, and the resource takes the state the reconciliation observed.

**When may Pinky resend?** Only when the adapter declares that the outside system honours idempotency keys (a payment
gateway that dedupes on an `Idempotency-Key` header, a webhook receiver that dedupes on an event id). Then a
reconciliation may be a resend with the same key. For a system that doesn't (a printer), the only way out of
`unknown` is a read. The adapter's declaration is a promise Pinky can't check (Rule levels, below).

```ruby
outside :printer do
  honours_keys false                    # a resend could start a second print
  reconcile { |printer| adapter.status(printer.address) }
end
```

### 4. One owner per resource: leases and fencing tokens

A command that needs exclusive use of a resource declares `fenced`. Before sending it, a holder takes a **lease** on
the resource: the holder, an expiry, and a **fencing token** one greater than the last token granted for it.

- A claim on a resource with an unexpired lease held by someone else is refused with `resource_claimed`.
- A fenced command carries its holder's token. The decision refuses it with `stale_token` unless the token is the
  resource's current one and the lease is unexpired at the decision's `now`.
- The relay forwards the token to the adapter, and the adapter passes it to the outside system when the system can
  check it, which is Kleppmann's rule: the system that holds the resource checks the token.
- **When the outside system can't check a token** (a printer can't), the relay re-reads the resource's current token
  in the transaction that marks the dispatch as sent, and only then sends. That narrows the window to the time
  between that commit and the bytes leaving; it doesn't close it. This RFC names that window under Rule levels rather
  than claiming it away.
- The lease lives on the resource's aggregate, so "at most one unexpired lease per resource" is a rule about one
  aggregate (Evans): it holds in every transaction, and it can be proved.

### 5. Observations: stale and duplicate updates refused

An operation that records news from an outside system declares it an **observation**, ordered either by a sequence
the system assigns, or by an observed-at time the system reports.

- An observation whose order value is **less than or equal to** the last accepted one for that resource is refused
  with `stale_observation`. A duplicate is equal, so it is refused the same way, and nothing that reacted to the first
  copy runs again.
- Order values are compared **only within one resource**, never across resources: two printers' clocks are never
  compared (Lamport: there is no global order without a shared clock, only the order each source gives its own
  events).
- An observation never moves a resource out of `unknown` unless it settles the dispatch that made it unknown, or the
  resource declares the observation a full reconciliation (a complete status report).
- **Silence** is an observation too: a resource that hasn't been observed within its declared `silence_after`
  becomes `unknown` (printfarm's `silent_means_unknown`).

### 6. Expectations: checked against current state before a command leaves

A command declares what it **expects** of the resource. The expectation is a guard on stored state, so it is checked
twice:

1. in the decision, against the state at that transaction, not the state the caller read earlier (agent B's
   "printer 3 is free" from t=-10 ms is not evidence at t=40 ms);
2. by the relay, in the transaction that marks the dispatch as sent, so a cancel recorded between the decision and
   the send stops it (the dispatch becomes `refused` locally, with reason `expectation_failed`, and never leaves).

An expectation may also bound **how old** the evidence may be: `fresh_within 10.seconds` refuses with `stale_state` when
the last accepted observation of the resource is older than that. Old evidence is not current state.

```ruby
command :start_print, on: Printer do
  key :command_id
  fenced
  expects { |p| p.status == :operational && p.bed_confirmed_clear }
  fresh_within 10                       # seconds since the last accepted observation
  deadline 30                           # never sent more than 30 s after the decision
  timeout 10                            # no reply within 10 s: unknown
end
```

### 7. Time as an explicit input

Leases, deadlines, timeouts, silence and freshness all read a clock, and the checker has none. So no rule reads a
clock. Every operation that needs time takes `now` as an argument, read once by the shell (the relay, the web layer,
the job worker) and passed in.

- In the checker, `now` is an input it chooses from a bounded set: the boundaries that matter (each lease expiry,
  deadline and timeout, each minus and plus one) and a few values beyond them.
- Each process's clock is monotonic. Two processes may disagree by up to a declared **maximum skew**, and the checker
  explores that skew. A lease is only treated as expired by another process once it is past its expiry plus the
  skew.
- A pause (the W1 garbage collection) is not special: it is a process whose `now` jumps forward between two of its
  steps.

### 8. What the checker explores

Proving one transition at a time shows each rule holds after every single step. The timelines in the Motivation are
about interleavings: several actors, a crash between two steps, an outside system that answers late or twice. So the
checker gets a model of each outside system and explores runs of these actors:

- **Callers**: two or more, each deciding commands with keys, reading possibly stale state.
- **The relay**: its steps (mark sent, send, record the reply) as separate steps, with a **crash** allowed between
  any two of them, followed by recovery.
- **The outside system**, a model with no clock that may, for each command: apply it and reply, refuse it, apply it
  and lose the reply, reply after the timeout, reply twice, or never answer. It emits observations, including late and
  duplicate copies.
- **Time**: `now` advancing per process, within the skew bound, so leases expire, deadlines pass and timeouts fire as
  explored events.

The four scenarios this RFC requires the checker to cover, each as a named run printfarm's trial reproduces:

1. **Racing callers:** two callers claim and command one resource at once.
2. **Crash between send and record:** the relay crashes after the send and before recording the outcome; recovery
   must leave the dispatch `unknown` and send nothing.
3. **Retry after a timeout that succeeded:** the system applied the command and the reply arrived after the timeout;
   the caller retries with the same key.
4. **Lease expiry:** the holder pauses past its lease; a second holder claims; the first resumes with its old token.

The bounds are stated with each result, for example *2 callers, 1 resource, 3 commands, 1 crash, skew 1, 4 time
values*. A result that holds within the bound is **searched**, never "proved".

### Rule levels

What Pinky guarantees for an app that declares commands, and how strongly. *Proved* means for every state and input
of one transition; *searched* means for every run within the stated bound; *runtime* means checked as the app runs,
with no claim beyond it.

| Rule | Level | Why |
|---|---|---|
| A key seen before with the same arguments never changes state again | proved | A guard on stored state, in one transition |
| A key reused with different arguments is refused | proved | Same |
| A settled outcome (`succeeded`, `refused`, `expired`) never changes | proved | The dispatch machine has no transition out of them |
| A resource with an unknown dispatch accepts no command with an expectation | proved | A guard on the resource's own state |
| At most one unexpired lease per resource, and tokens only grow | proved | One aggregate, one transition |
| A command with a stale token is refused by the store | proved | A guard on the resource's own state |
| A stale or duplicate observation is refused | proved | A comparison with the stored watermark |
| A command's expectation holds on the state of the transaction that decides it, and of the one that sends it | proved | A guard, checked in both transactions |
| No two effects reach the outside system for one key, across crashes and retries | searched | Needs interleavings of relay steps and the system model |
| A cancel recorded before a start's reply is never undone by it | searched | Needs the reply's interleaving with the cancel |
| A stale holder's command never reaches the system after another holder's (fencing end to end) | searched, plus runtime | Searched up to the relay's send; the last step is the adapter's |
| An unknown resource is eventually reconciled when the system answers | searched | Liveness: needs the system to answer within the bound |
| The outside system honours keys when the adapter says it does | runtime | A promise about someone else's system |
| A system that can't check tokens never acts on a stale command | not guaranteed | The window between the relay's last check and the bytes leaving (section 4) |
| Rules hold when clocks drift beyond the declared skew | not guaranteed | The skew is an input; beyond it, nothing is claimed |

### Gaps, named

- **The checker can't explore interleavings yet.** Every *searched* row above depends on the concurrency and crash
  exploration RFC that printfarm will co-write. Until it is accepted and built, those rows are tested, not searched,
  and Pinky's output must say so.
- **The model of an outside system is only as good as the adapter's honesty.** If a printer can apply a command
  without ever reporting it, no reconciliation will find it. Pinky checks the app against the model, not the model
  against the printer.
- **The send window for systems that can't check tokens** stays open by a few milliseconds per send. A pause inside
  that window is exactly W1's timeline. An app that can't accept it needs an outside system that checks tokens, or a
  hardware interlock.
- **Keys are kept as long as their retention** (Unresolved question 2). A retry after the key is pruned is a new
  command.

### The smallest safe version

Ship it in three steps, each a release that keeps every door open for the next.

**Step 1: keys, dispatches, the unknown outcome, observations and expectations** (sections 1, 2, 3, 5, 6, 7). Every
row marked *proved* in the table, except the two about leases and tokens, is in this step. The app runs **one relay
per resource**: Pinky refuses to start a second relay for the same resources, using a store-level lock.

*Risks it leaves open:*
- With one relay, a relay that pauses still holds its dispatches. Deadlines and the relay's second expectation check
  bound the damage (a stale start is refused or expires), but a pause between that check and the send can still
  deliver a command against a state that just changed. This is the same window as in section 4, with one sender.
- No ownership of a resource across callers beyond what each command's expectations check. Two agents racing to
  start jobs on one printer is safe (the first decision moves printer 3 to `starting` in the same
  transaction as its dispatch, so the second's expectation fails), but
  long-running ownership (a worker that holds a printer for a whole print) isn't expressible.
- Every *searched* row is tested only, until the checker can explore interleavings.

**Step 2: leases and fencing tokens** (section 4), with more than one relay allowed.

**Step 3: the checker's exploration** (section 8), once concurrency in the checker is accepted.

printfarm's own plan follows this order: M1 and M2 need step 1; M3, which needs one owner per printer, waits for
step 2.

## Contract changes

All compatible: Pinky has no released surface yet. The stored formats are new and listed because RFC 0001 requires an
RFC for any stored format.

- `outside` (DSL keyword): added, compatible — declares an outside system, its adapter, whether it honours keys, and
  how to reconcile.
- `command` (DSL keyword): added, compatible — an operation whose effect happens in an outside system.
- `key`, `fenced`, `expects`, `fresh_within`, `deadline`, `timeout` (command options): added, compatible — the
  guarantees of sections 1, 4 and 6.
- `observation` with `ordered_by :seq` or `:observed_at`, and `silence_after` (DSL): added, compatible — inbound
  updates, refused when stale or duplicate.
- Lease operations `claim` and `release` on a resource: added, compatible — section 4.
- Refusal codes `key_reused`, `resource_unknown`, `resource_claimed`, `stale_token`, `stale_observation`,
  `stale_state`, `expectation_failed`, `deadline_passed`: added, compatible — every refusal path has a code an agent
  can act on.
- Outcome values `pending`, `succeeded`, `refused`, `expired`, `unknown`: added, compatible — part of the public result
  of a command.
- Stored dispatch records (key, arguments' digest, resource, token, deadline, outcome, reply): new stored format — the
  outbox, and the idempotency record.
- Stored lease and observation watermark on the resource's aggregate: new stored format — sections 4 and 5.

## Rule changes

Added: every rule in the Rule levels table, at the level stated there. None is removed or weakened. The rows marked
*searched* start as tested only, and Pinky reports them at that level until step 3.

## Migration path

None: there is no code and no app yet. An app adopting it declares its outside systems and turns the operations that
talk to them into commands.

## Trial

Pending. Pinky has no code yet. When step 1 has a build, printfarm will write M1's and M2's contracts against it on a
branch (printers, status observations, the queue with keys), run the checker on the M1 and M3 timelines above, and
report here what broke and what was awkward. Step 2 gets the same trial with M3's leases.

## Prior art

- **The prototype's jobs** (`pinky-shop-sample`, `docs/design/jobs.md` at `263f489`). Carried over as ideas, no code:
  the transactional outbox (§1 and §4.1: a job is written in the transaction that appends its event, so it is never
  lost and never exists for a rolled-back change); a key stable across retries, handed to outside systems
  (`job.key`, §4.3); the attempt number as a fencing token, so a late `Succeed` from a reclaimed attempt is refused
  `:stale` (§5.1); and time passed in as `now`, never read in pure code (§2). Its lessons: impure handlers
  (`transactional: false`) were only at-least-once, and the idempotency was left to each handler (§4.4), which is the
  gap this RFC closes; its fencing stopped at the store (the outside system saw the key, never the attempt); `now` as
  a sampled, non-monotonic input made "eventually" goals hold or fail depending on the other probes, so they were
  dropped (§14.2), which is why this RFC models each process's clock as monotonic with bounded skew; and the
  exponential backoff made `Fail` and `Reclaim` unprovable on 3 of 714 paths (§5.1), a reminder to keep time
  arithmetic linear in rules.
- **The prototype's MCP surface** (`docs/design/mcp.md` at `263f489`). Every tool's `idempotentHint` followed from the
  operation's `idempotent?` (§4.1), and none of the shop's seven tools was idempotent, `payments_authorize`
  included (§9 tools table): a retried MCP call could authorize twice. `openWorldHint: false` was a constant, since
  *"a Pinky app is a closed domain"* (§4.1). A command breaks that assumption, so a tool over a command is open
  world. Business refusals were tool results with a code, never protocol errors (§1), which this RFC keeps for every
  refusal code above. Two writers were made safe by `BEGIN IMMEDIATE` and a stream version check (`:conflict`, §9),
  which is optimistic concurrency inside the store, not fencing beyond it.
- **Payment gateways' idempotency keys** (for example Stripe's `Idempotency-Key` header): the same key returns the
  first response, a key reused with other parameters is an error, and keys are pruned after a retention window. This
  RFC takes the first two as is and leaves retention open.
- **Kafka's idempotent producer**: a producer id and a per-partition sequence, so the broker drops duplicates and
  out-of-order writes. The same idea as observations ordered by sequence, applied on the receiving side.
- **Chubby's sequencers and etcd's lease revisions**: a lock service that hands out a number the resource checks,
  the systems Kleppmann's fencing token generalises.
- **OctoPrint and PrusaLink** (printfarm's future backends): as far as printfarm knows, neither accepts a command id
  or a token. printfarm's trial will confirm it; if so, they are the "can't check tokens, doesn't honour keys" case,
  and section 4's named window applies to them.

## Grounding

- **Kleppmann, *Designing Data-Intensive Applications*, ch. 8 (the trouble with distributed systems).** A timeout
  can't tell a lost request from a lost reply or a slow node, so the unknown outcome is the honest one. A process
  pause can outlive a lease, so leases need fencing tokens, checked by the resource. **Departure:** Kleppmann's
  resource is storage that can check a token. A printer can't, so Pinky checks it in its store and in the relay, and
  names the remaining window instead of claiming the rule.
- **Kleppmann, ch. 9 (consistency and consensus).** Ordering and causality: a per-resource sequence gives a total
  order within one resource, which is all observations need; nothing here needs a total order across resources, so
  nothing needs consensus. Leases are granted by the app's own store, which is the single source of truth for them.
- **Lamport, "Time, Clocks, and the Ordering of Events in a Distributed System" (1978).** Physical clocks on
  different machines can't order events; a counter each source keeps can. Hence observations compared only within one
  resource, by its own sequence, and an explicit skew bound wherever two processes' clocks meet (leases).
- **Lamport, *Specifying Systems*: safety and liveness.** Every *proved* rule is a safety property; "an unknown
  resource is eventually reconciled" is liveness and depends on the outside system answering, so it is only ever
  searched, under a stated bound.
- **Helland, "Idempotence Is Not a Medical Condition" (ACM Queue, 2012).** Messages are retried, so the receiver
  must remember what it did, keyed by something the sender chose, and answer the retry with the first result.
  **Departure:** Helland's receiver is idempotent; a printer isn't. Pinky becomes the idempotent edge: it remembers
  the key, and when it can't know whether the printer acted, it says `unknown` rather than resending.
- **The transactional outbox** (Richardson, *Microservices Patterns*, and the pattern of the same name). The dispatch
  is written with the decision and sent afterwards, so a crash never loses a command or sends one for a rolled-back
  decision. **Addition:** the outbox usually ends at "sent at least once"; here the relay's crash recovery leads to
  `unknown`, not to a resend, unless the outside system honours keys.
- **Nygard, *Release It!*: integration points and timeouts.** Every call to an outside system has a timeout, and the
  caller decides in advance what a timeout means. Here it always means `unknown`.
- **Evans, *Domain-Driven Design*: aggregates.** The lease and the observation watermark live on the resource's
  aggregate, so their rules are one-aggregate rules, which Pinky can prove, rather than cross-aggregate rules it can
  only search.

## Alternatives

1. **Do nothing; each app builds its own.** printfarm would write an extension for printers, storefront one for
   gateways, chirp one for webhooks. Each gets a different subset right, and none of their rules is proved, because
   the prover sees only what Pinky declares. Declined: these rules are where hardware gets damaged and money is
   charged twice.
2. **Treat a timeout as a failure and retry.** The usual default, and the bug in printfarm's "retry after a timeout
   that succeeded": a second upload and start over a running print, or a second capture. Declined.
3. **Fencing first, keys later.** Fencing is the rule that protects against W1's pause. But keys, the unknown outcome
   and observations are needed by every app from its first command, while leases are needed only by apps with
   long-held ownership. Keys first ships the broadly useful part and keeps the store's format open for leases.
   Discussion may reverse this order; see Unresolved question 7.
4. **A library outside the core** (`pinky-outside`), like the prototype's jobs. Lighter for apps that never talk to
   an outside system. But the idempotency key and the expectation belong to the operation itself and must be visible
   to the prover, so at least those are core. See Unresolved question 5.
5. **Distributed transactions with the outside system** (two-phase commit). Printers, gateways and webhook
   receivers don't take part in one. Not available.

## Unresolved questions

To settle in the discussion. Each has the author's proposal.

1. **Key scope:** (a) per command and key, whoever calls; (b) per command, key and actor; (c) per resource and key.
   Proposed: (a), with the first caller recorded, and a reuse by another actor refused `key_reused`, so an agent's
   retry after reconnecting as a new session still matches.
2. **Key retention:** (a) forever; (b) a window declared per command, with a framework default; (c) until the
   resource's next settled command. Proposed: (b), with a default no shorter than the longest deadline plus timeout,
   and the retention reported in the command's contract. printfarm's roadmap already names "keys kept forever" as a
   risk (M2).
3. **Replaying refusals:** (a) a retry gets the first result, refusals included; (b) only successes are replayed, a
   refusal is re-decided. Proposed: (a), as Helland and payment gateways do; a caller that wants a fresh decision
   uses a new key.
4. **Resending after unknown:** (a) never: only a read reconciles; (b) allowed when the adapter declares the outside
   system honours keys. Proposed: (b).
5. **Where it lives:** (a) all in the core; (b) keys, expectations and observations in the core, the relay and
   adapters in a library beside jobs; (c) all in a library. Proposed: (b).
6. **Sequences that reset:** a printer's sequence restarts at 0 after a reboot. (a) a pair (epoch, sequence), the
   epoch from a boot id the adapter reports, with a new epoch accepted only through reconciliation; (b) observed-at
   times only for such systems; (c) the adapter's job. Proposed: (a), but printfarm wants other apps' cases first.
7. **Order of the steps:** (a) as proposed: keys and unknown first, fencing second; (b) fencing in the first step.
   Proposed: (a). printfarm will not ship M3 before step 2 either way.
8. **The time model:** (a) a monotonic clock per process with a declared maximum skew between processes; (b) `now`
   as a free, non-monotonic input, as in the prototype. Proposed: (a), since (b) made liveness goals unstable in the
   prototype (jobs.md §14.2).
9. **The word for it:** (a) *outside system*; (b) *external system*; (c) *port*, after hexagonal architecture.
   Proposed: (a), the word printfarm's domain already uses. *Port* names the code, not the thing it talks to.

Deliberately left out: exactly-once effects in an outside system (not achievable; this RFC gives one effect per key
where the system honours keys, and an honest `unknown` where it doesn't); compensation and sagas; retry backoff and
scheduling (the jobs RFC); circuit breakers; how the MCP surface maps commands to tools, beyond requiring the key
(the MCP RFC).

## Discussion

None yet.
