# Pinky's documentation

These pages are for people who build apps with Pinky. They assume you know Ruby, and nothing about Pinky.

Each page does one job, and its folder says which ([Diátaxis](https://diataxis.fr) describes the four):

| Folder | What goes there |
|---|---|
| `docs/tutorials/` | Lessons. You learn Pinky by building something that works. |
| `docs/how-to/` | Recipes. You have a task, and the page gets it done. |
| `docs/reference/` | Facts to look up: commands, options, keywords. |
| `docs/explanation/` | Reasons: why Pinky works the way it does. |

## Pages

**How-to**
- [Move an app to the file layout](how-to/move-to-the-file-layout.md)

**Reference**
- [The `pnk` command](reference/pnk.md)
- [`inputs`: what a caller passes to a call](reference/inputs.md)
- [Glossary: Pinky's words and their usual terms](reference/glossary.md)

**Explanation**
- [Every operation is a contract](explanation/every-operation-is-a-contract.md)
- [Why Pinky declares with a DSL](explanation/why-a-dsl.md)
- [Why apps pin Pinky's version](explanation/why-apps-pin-pinky.md)

## Coming

| Page | Folder | Waits for |
|---|---|---|
| Getting started | tutorials | [#31](https://github.com/sophiedeziel/pinky/issues/31) |
| Choosing the bounds of the search | how-to | [#80](https://github.com/sophiedeziel/pinky/issues/80) |
| Every keyword an app writes | reference | [#100](https://github.com/sophiedeziel/pinky/issues/100) |
| Writing a spec, and reading what the checks say of it | how-to | [#185](https://github.com/sophiedeziel/pinky/issues/185) |
| `pnk check`, `pnk explain` and `pnk diff` | reference | [#29](https://github.com/sophiedeziel/pinky/issues/29) |
| How strongly each rule is known to hold | explanation | [#26](https://github.com/sophiedeziel/pinky/issues/26) |

Pinky's design decisions, with their full reasons, are in the [RFCs](../rfc/README.md).
