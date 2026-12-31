---
name: writing-docs
description: How to write Pinky's documentation: the getting-started guide, how-to guides, reference pages, explanations, the README, and the words in `pnk`'s messages. Use before writing or reviewing any doc page, a guide section, a README change, or the text a user reads in an error or `Next:` line.
---

# Writing Pinky's documentation

Pinky's docs are judged by one reader: someone who knows Ruby, has never seen Pinky, and learns it from the docs
alone. tickoff is that reader: it reviews every guide, and what it can't follow is a bug in the docs.

This skill applies two books from the engineering canon (`.ultimate/skills/engineering-canon/SKILL.md`):
**Diátaxis** for the shape of each page, and **Docs for Developers** for how to write and test it. The plain-language
standard **ISO 24495-1:2023** is the test for each page and each `pnk` message: its readers find what they need,
understand it on the first read, and can act on it. Sections 2 and 3 are how to pass that test.

## 1. Decide what kind of page it is, before writing a word

Every page is exactly one of four kinds (Diátaxis). Mixing them is the most common reason a doc fails.

| Kind | The reader wants to… | It reads like | Pinky examples |
|---|---|---|---|
| **Tutorial** | learn, by doing something that works | a lesson: "we'll build…", every step succeeds | Getting started: from `pnk new` to a first proved rule and a found bug (#31) |
| **How-to guide** | get one task done, which they already have | a recipe: goal, steps, done | Choosing the bounds; moving an app to the new layout; upgrading Pinky |
| **Reference** | look up a fact | a map, shaped like the code: complete, dry, the same layout on every entry | each DSL keyword; each `pnk` command, its options and exit codes; `pinky.yml`'s keys |
| **Explanation** | understand why | a discussion: context, trade-offs, alternatives | guarantee levels; why a proof beats a search; why apps pin versions; why Pinky loads by kind |

How to tell them apart when writing:
- **A tutorial never explains at length,** never offers choices, and never leaves the reader stuck. Link to the
  explanation instead. Choose one path and make it work on a clean machine.
- **A how-to assumes the reader knows what they want.** It starts from their goal ("To raise the search's limit for
  one module…"), not from Pinky's concepts.
- **Reference states facts, without teaching or persuading.** Every keyword's entry has the same parts in the same
  order: what it is, its arguments, an example, what it refuses, and the RFC.
- **An explanation can have opinions and history.** The RFCs are Pinky's explanations for contributors. An explanation
  page for users says the same thing shorter, links the RFC, and never names apps.

If a page needs two kinds, make it two pages and link them.

## 2. Know the reader (Docs for Developers)

Before drafting, write down in one line who reads the page, what they already know, and what they can do after
reading it. For Pinky, assume this by default:
- they know Ruby and Bundler, and maybe Rails;
- they don't know DDD, event sourcing, model checking or SMT;
- they want their app to work, not to learn verification.

So a page introduces any concept from DDD, event sourcing or verification in one plain sentence the first time it
appears, then uses it.

## 3. Words

- **Official names first** (project memory `official-names-over-jargon`, Sophie's rule). Use the term Ruby, Rails or
  DDD already has. Where Pinky's keyword differs, give the standard term once: "a guard (a precondition, in Design by
  Contract)".
- **One word, one meaning,** everywhere: the RFCs, the docs, `pnk`'s messages and the code. If the docs need a word the
  RFCs don't have, the word is wrong or the RFC is missing it.
- **Plain sentences:** active voice, present tense, "you". Short sentences; one idea each. No "simply", "just",
  "obviously" or "easy".
- **Never promise what the RFCs don't.** For example, a listing's rows have no promised order, so an example must not
  look sorted by accident. A guarantee level is written exactly as Pinky reports it.
- **No app names** in Pinky's own docs, as in RFCs. Use the ferry company from `pnk new` and RFC 0008 as the running
  example.

## 4. Code and output

- **Every example runs.** The examples come from a real app: the `pnk new` template or the ferry company in the test
  support. A guide's commands and outputs are re-run before each release (#32). Never hand-edit output.
- **Show the output** after every command in a tutorial, so the reader can tell they're on track.
- **Copyable blocks:** one command per block, without a `$` prompt, and never mixed with its output.
- **Show the failure too:** a broken rule, the `Next:` line, and the fix. That is Pinky's whole point, and readers
  remember it.

## 5. Messages are docs

Every message `pnk` prints is a doc page of one paragraph (RFC 0008):
- it says what happened, in the reader's terms (their file, their class, their rule), not Pinky's internals;
- it ends with a `Next:` line, an action the reader can take now, which actually works when followed (#94's nested
  module lesson: test every `Next:` by doing what it says);
- it prints once: no second raw Ruby error after Pinky's message (#89).

## 6. Test the docs before calling them done

1. **Follow it yourself** from a clean folder, exactly as written. Every step must work with no knowledge the page
   doesn't give.
2. **Ask tickoff to follow it** as a newcomer (it reviews as a user, never writing framework code) and fix what it
   trips on.
3. **Check every claim** against the merged RFC and the code on `main`. A doc that disagrees with the code is a bug in
   one of them; find out which.
4. **Check the links,** to RFCs, issues and other pages.

## 7. Keeping docs current

- A PR that changes behaviour a user sees updates the docs in the same PR: the reference entry, the message, and the
  guide if it uses it.
- When an RFC renames something, the docs change with the rename.
- The guide's outputs are re-run before every release (#32).
- A docs gap a lead reports is an issue labelled `documentation`.

## 8. Where things go

Docs live in the Pinky repo, next to the code they describe. Before adding a page, check where the existing docs live
(`README.md`, `docs/` if it exists, and the guide issue #31) and follow that layout. Propose a new top-level folder
on its issue first. Writing docs is content: it goes through a branch and a PR, like code.
