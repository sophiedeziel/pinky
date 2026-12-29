# RFC 0026: An RFC says what is in scope, out of scope and to follow up

- **Status:** accepted
- **Author:** Pinky maintainer
- **Decider:** Sophie Déziel
- **Pull request:** sophiedeziel/pinky#268
- **Amends:** RFC 0001 (the sections of an RFC)
- **History:** draft 2026-12-29 · discussion 2026-12-29 · accepted 2026-12-29 (merged as PR #268)

## Summary

Every new RFC has a Scope section, right after Motivation, with three short lists: what it decides, what it leaves out
and why, and what is meant to follow, each with its issue. Today, what an RFC leaves out has no fixed place, and a
reader can't tell "we won't" from "we will, later".

## Motivation

Sophie asked for it on 2026-12-29: "RFCs should have an `in scope/out of scope` section", and then
"`in scope/out of scope/follow up` actually".

RFC 0001 gives what is left out half a sentence, under Unresolved questions: "what is deliberately left out". That is
near the end of the file, and beside questions that block the RFC. The authors put it elsewhere:

- **10 of the 19 RFCs on `main`** have a part called "Left to later RFCs", or nearly, inside Design. Six of them then
  use Unresolved questions only to point back to it.
- **That part mixes two things.** In RFC 0012, "symmetry reduction" and "bounds for one operation" are rows of the
  same table. Nothing says whether either one is planned, and neither row names an issue.

So a reviewer finds out late what the RFC doesn't try to do, and may ask for it in the meantime. And work that
everyone meant to do has no issue to keep it from being forgotten.

## Scope

**In scope:**
- the Scope section: its place, its three lists, and what goes in each;
- the change to Unresolved questions that follows from it.

**Out of scope:**
- **Adding the section to accepted RFCs.** They are the record of what was decided, and rewriting them would change no
  decision.
- **A tool that checks for the section.** The author and the reviewers read every RFC, and can see that it is missing.

**Follow up:** None.

## Design

### An example

The ferry company's app wants to cancel a sailing. The RFC is made up, and so are its issue numbers. Its author writes
this, right after Motivation:

```markdown
## Scope

**In scope:**
- an operation that cancels a sailing, and what it refuses;
- giving their rides back to those who boarded with a pass.

**Out of scope:**
- **Cancelling after departure.** The passengers have had their crossing, so there is nothing to give back.
- **Moving passengers to another sailing.** They choose one themselves, with the rides they got back.

**Follow up:**
- telling the passengers that their sailing is cancelled (#412);
- a listing of the sailings cancelled in a month (#413).
```

A reviewer who wonders about passengers who would rather take the next ferry finds the answer before reading the
design: it was thought of, and left out for a reason. They can disagree with that reason. And nobody has to ask
whether the passengers will be told, since #412 says so.

### The three lists

| List | What goes in it | What it promises |
|---|---|---|
| **In scope** | What this RFC decides | That the Design settles each item |
| **Out of scope** | What the RFC could reasonably cover and doesn't, each with its reason | Nothing. It may come one day, or never |
| **Follow up** | What we mean to do later, each with its issue before the RFC is accepted | That it is meant to be done. Not when, and not how |

- **All three are always there.** "None" is a valid answer for Out of scope and Follow up.
- **An item is out of scope only if a reader could expect it.** "It doesn't make Pinky slower" isn't one.
- **An item is in one of the three lists only.** If it has an issue because we mean to do it, it is a follow up.
- **"Later" isn't a reason to be out of scope.** If we mean to do it, it is a follow up.
- **A follow up is work beyond what the RFC decides.** Building the RFC isn't one.
- **A follow up isn't accepted in advance.** If it needs an RFC of its own (RFC 0001), it still does.

### What stays elsewhere

| | Where it goes |
|---|---|
| A known gap or a limit of what is proposed | In Design, with what the proposal costs |
| A question that must be settled before the RFC is accepted | Unresolved questions |
| Another way to reach the same goal | Alternatives |

A gap in Design that we mean to close is also a follow up, with its issue. One we don't mean to close says so in Design.

So Unresolved questions no longer holds "what is deliberately left out".

### What it costs

An RFC gets one more section, and each follow up needs an issue before the RFC is accepted. A short RFC may have
little to say there. And the lists can go stale: they say what was meant when the RFC was accepted, and the issue says
what happened since.

## Contract changes

None. This RFC changes the process, and no code.

## Rule changes

None.

## Migration path

Apps do nothing. RFC 0001 and `rfc/0000-template.md` are edited in this pull request, so they read as the current
rule.

- **Accepted RFCs don't change.**
- **RFCs that are open add the section,** except one that was already waiting for its merge when this was decided.

## Prior art

- **Google's design docs** have ["Goals and
  non-goals"](https://www.industrialempathy.com/posts/design-docs-at-google/) near the start. A non-goal there is
  something that could reasonably be a goal, and was chosen not to be. **Kept:** that test, for Out of scope.
- **Rust's RFC template** ends with ["Future
  possibilities"](https://github.com/rust-lang/rfcs/blob/master/0000-template.md), and says that an idea listed there
  is no reason to accept the RFC. **Changed:** a follow up here is meant to be done, so it has an issue. An idea that
  nobody plans is out of scope, or isn't listed.

## Grounding

- **Winters, Manshreck and Wright, *Software Engineering at Google*, ch. 10 (documentation).** A good design document
  covers its goals, and not only how it is built. **Departure:** follow ups are a list of their own, because an
  intention without an issue is easily lost.

## Alternatives

1. **Do nothing.** What is left out stays under Design in most RFCs, and under Unresolved questions by the rule.
2. **Two lists, in scope and out of scope.** Shorter, and Sophie's first wording. But "not in this RFC" would still
   mean both "never" and "next month".
3. **Keep "Left to later RFCs", and make it a rule.** It is what authors do already. But it comes after the design,
   when the reviewer has already wondered, and it has no place for what we don't mean to do.

## Unresolved questions

None.

## Discussion

### Before this RFC opened

**Sophie (decider)** asked for the section on 2026-12-29, in two messages: "RFCs should have an `in scope/out of scope`
section", and then "`in scope/out of scope/follow up` actually". Taken, with three lists.

She was then asked which existing RFCs get it. Her answer: the open ones, except the one in #224, and merged ones don't
change. Taken, under Migration path.

### First round

Two leads reviewed `0b49bb6`. Both approve, and both find an issue for each follow up worth its cost. A shop's lead also
agrees with the three points that go past Sophie's words. Sophie merged that version, and these points were added after:

- **A gap that we mean to close had two homes** (a to-do app's lead, and a shop's lead agrees). Taken: it stays in
  Design, and is a follow up too.
- **"Later" could be given as a reason, to avoid the issue** (a shop's lead). Taken.
- **The deadline of a follow up's issue was only under What it costs** (a shop's lead). Taken: the three lists, RFC
  0001 and the template say it.
- **Is building the RFC a follow up?** (a shop's lead). No, and the text now says so.
