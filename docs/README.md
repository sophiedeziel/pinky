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

**Tutorial**
- [Getting started](tutorials/getting-started.md): start here if Pinky is new to you

**How-to**
- [Work from a spec](how-to/work-from-a-spec.md): the requirements first, then the design, then the code
- [Choose the bounds of the search](how-to/choose-the-bounds.md)
- [Test an app](how-to/test-an-app.md)
- [Call an app from other code](how-to/call-an-app.md)
- [Move an app to the file layout](how-to/move-to-the-file-layout.md)

**Reference**
- [The keywords of an app](reference/keywords.md)
- [The settings in `pinky.yml`](reference/settings.md)
- [The `pnk` command](reference/pnk.md)
- [`inputs`: what a caller passes to a call](reference/inputs.md)
- [Glossary: Pinky's words and their usual terms](reference/glossary.md)

**Explanation**
- [Every operation is a contract](explanation/every-operation-is-a-contract.md)
- [How strongly a rule holds](explanation/how-strongly-a-rule-holds.md)
- [What a pass rests on, and its known holes](explanation/what-a-pass-rests-on.md)
- [Why Pinky declares with a DSL](explanation/why-a-dsl.md)
- [Why apps pin Pinky's version](explanation/why-apps-pin-pinky.md)

## Coming

| Page | Folder | Waits for |
|---|---|---|
| Work from a spec: the progress report, `--strict` and the ratchet | how-to | [#183](https://github.com/sophiedeziel/pinky/issues/183), [#184](https://github.com/sophiedeziel/pinky/issues/184) |

Pinky's design decisions, with their full reasons, are in the [RFCs](../rfc/README.md).
