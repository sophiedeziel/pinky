# #196: the prover tries more than one text

**In short:** the prover finds the text that breaks a rule in the three cases of #196, and still never says "proved" where a
real text breaks it. Two changes: each kind of text that the prover makes is a whole list of real texts, and a flow is
played with other values when an earlier part refuses the first ones.

## Where texts are made today

Z3 answers a path with two numbers for each text: its length, and the number of its characters
(`Prover::SymbolicText.number`). The prover then makes a real text in `Proof::Unknowns#text`:

1. A number that belongs to a real text of that length is that text (`exact`).
2. Otherwise `other_text` looks for a text that answers every condition about the characters. It tries the lists that
   `kinds` gives: one character repeated (letters, wide spaces, ASCII spaces, the NUL), a NUL before wide spaces, and two
   blank characters mixed. It takes `asked.size + 1` texts of each list, since each condition rules out one text at most.
3. Texts compared with each other are made together (#171, #200, #201), one after the other.
4. No text found: `Induction#unmade` says the rule isn't followed ("there may be none"), and the rule reads "searched".
5. #173 (3351fb7) uses the same lists in `Unknowns#unreal`, for vacuity only. It tries every blank text of 3 characters or
   fewer (`of_kind`), and leaves out a kind of text that no real one has.

A finding is then played as plain Ruby. Only one text is made for each path.

## Why one text misses a counterexample

- **A list is shorter than the kind of texts it stands for.** Blank texts of 3 characters with a NUL: 127 exist, the
  lists make 13. A wide space then a NUL (`"\u00A0\0"`) is never made. A rule that lists every made one leaves no text,
  and step 4 says "there may be none", though a real text breaks it.
- **Through a flow, an earlier part can refuse the one text.** `Induction#through_a_flow` makes one input for the part, and
  plays every run of the flow with it. When the first part refuses it, no run goes wrong. The finding is only
  "unconfirmed", though another text gets through and breaks the rule.

What `main` says for each (`~/.local/share/pinky-196/repro/cases.rb`, each in its own process):

| Case | main | plain Ruby |
|---|---|---|
| blank3: lists the 13 made blank texts of 3 characters with a NUL | searched, "there may be none" | `"\0\0\t"` breaks it |
| wide-nul: lists every NUL + wide space pair | searched, "there may be none" | `"\u00A0\0"` breaks it |
| flow: the first part refuses `"a"`, the rule breaks for every other letter but `"b"` | searched, unconfirmed with `"a"` | `"c"` breaks it |

None of them reads "proved". So this is a missed counterexample, never a false proof.

## Options

**A. More texts per path.** Each list in `kinds` stays first, so that the texts a person meets come first and the apps'
findings stay the same. For one character, those lists already hold every text of each kind but the letters. For two
characters or more, whole lists come after them, one for each kind of text that Z3's numbers tell apart: the
length, whether `strip` leaves nothing, and whether the text, or what `strip` leaves of it, is only spaces. Each is
lazy (`repeated_permutation`), so a long text costs only the texts that are tried.
Then "one more text than the questions" is true for every kind. A kind with fewer texts than the questions is tried
whole. Cost: only on a path where Z3 leaves a text open and the short lists run out, which none of the four apps meets
(to be measured below).

**B. Ask Z3 for a second model.** For a flow: when no run of the flow goes wrong with the input that was made, ask Z3
again without each text of that input (its length and characters, or only its length when it is empty), make the input
again with those conditions too, and play again. At most `AGAIN = 3` inputs. Integers are kept: the issue is about
texts, and leaving out an integer that the path fixes would end the search early. Cost: one question and the flow's runs
for each new input, only on a creation that only a flow calls, and only when nothing went wrong.

**C. Lower the level.** Not needed: the rule already reads "searched" in every case above, and the message names the
limit. It stays the fallback when A and B find nothing.

**Pick: A and B.** A alone doesn't help the flow: `"a"` is a real text, and answers every condition of the part. B
alone doesn't help the lists: Z3 has no say in which text of a kind is made.

Not done here: asking Z3 again for a kind that has no real text in the induction, as #173 does for vacuity. That would
prove the true twins below, which read "searched" today. It proves more, so it gets its own issue.

## Odd code that I tried each option on

- **Two texts compared with each other** (`a == b`, `a != b`, a text equal to one field and not to another): texts are
  still made together, with A's longer lists. B excludes the whole input, so two texts stay as they were found.
- **A text's length**: Z3 fixes it. Every text of A's lists has exactly that length.
- **A text passed to another field** (an earlier part that answers a field, a flow that renames it): B excludes only what
  Z3 found for the operation. An earlier part's answer still wins, as in `play_flow`.
- **Two texts in one input**: B leaves out each one by itself, so a run that needs one of them kept as it was isn't tried.
  The finding then stays "unconfirmed", as on main.
- **The true twins** (every real text listed): A tries the whole kind and finds none, so the rule reads "searched" with
  "there may be none", as on main. Never "proved".
- **An empty text**: its number says nothing, so B excludes it by its length alone.

## What was checked

- `pinky-core/test/proof_of_many_texts_test.rb`: the three cases, an empty text refused by a flow, and
  `texts.first(1)` (the issue's last comment), with their true twins. 4 of its 8 tests fail on main; the twins pass on
  both, and never read "proved".
- Planted faults: 7 caught out of 7.
- Levels of the four apps, short searches: the same as main. CPU with each app's own settings: chirp 85.8 s to 82.8 s,
  tickoff 67.2 s to 65.5 s, storefront 229.8 s to 228.2 s, printfarm 4.0 s to 4.0 s, all within noise. No app's path
  reaches the new lists or the new inputs.
