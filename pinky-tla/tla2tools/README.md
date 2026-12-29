# TLC and SANY

`tla2tools.jar` is TLC, the model checker for TLA+, with SANY, its parser. Pinky runs both to check a spec (RFC 0016,
"Java, for the checks only"). It is an unchanged copy of an official release, and Pinky checks its fingerprint before
each run.

| | |
|---|---|
| Release | TLA+ Tools 1.8.0, published on 2026-12-27, built from `52a6ba2d8259ab43c365cc525d4f36e4da2986c9` |
| From | <https://github.com/tlaplus/tlaplus/releases/download/v1.8.0/tla2tools.jar> |
| Size | 4,515,185 bytes |
| SHA-256 | `660e7b331afbf57249801377f8352d12d953c838bf94e1dedd6b4c42bc6766c8` |

The fingerprint is the one that GitHub lists for that release's file. GitHub doesn't mark the release as one that can't
change, which is one more reason to keep the copy here.

## Licences

Each part keeps its own licence. Pinky's MIT licence doesn't cover this folder. The texts are in `licences/`.

| Part | Licence | Text | Source code |
|---|---|---|---|
| TLA+ Tools: `tlc2`, `tla2sany`, `pcal`, `tla2tex`, `util`, `model`, and two empty stand-ins for classes of Eclipse Xtext | MIT | `TLA-MIT.txt`, and `TLA-MIT-2019.txt`, which is the `License.txt` in the jar | <https://github.com/tlaplus/tlaplus> |
| TLA+ Formatter 0.3.0, changed by the TLA+ Tools: `formatter` | Apache-2.0 | `CommonsMath-Apache-2.0.txt` | <https://github.com/tlaplus/tlaplus-formatter> |
| Jakarta Mail 1.6.8 | EPL-2.0, or GPL-2.0 with the Classpath exception | `EPL-2.0.md`, `JakartaMail-NOTICE.md` | <https://github.com/eclipse-ee4j/mail> |
| Eclipse LSP4J 0.21.1 | EPL-2.0 | `EPL-2.0.md`, `LSP4J-NOTICE.md` | <https://github.com/eclipse-lsp4j/lsp4j> |
| JavaBeans Activation Framework 1.1 (Apache Geronimo) | Apache-2.0 | `CommonsMath-Apache-2.0.txt`, `Activation-NOTICE.txt` | <https://geronimo.apache.org/> |
| Apache Commons Math, some classes | Apache-2.0, and those it lists | `CommonsMath-Apache-2.0.txt`, `CommonsMath-NOTICE.txt` | <https://github.com/apache/commons-math> |
| Gson 2.14.0 | Apache-2.0 | `CommonsMath-Apache-2.0.txt` | <https://github.com/google/gson> |
| prettier4j 0.3.2 | Apache-2.0 | `CommonsMath-Apache-2.0.txt` | <https://github.com/opencastsoftware/prettier4j> |
| JLine 3.25.0 | BSD-3-Clause | `JLine-BSD-3-Clause.txt` | <https://github.com/jline/jline3> |

The jar itself doesn't name the licences of LSP4J, the Activation Framework, Gson, prettier4j and the TLA+ Formatter. They
were read in the jars that the release was built from, on Maven Central, or in the project's repository.

- **The TLA+ Formatter** was copied into the TLA+ repository from <https://github.com/tlaplus/tlaplus-formatter> at
  `7aa6a56`, which is its v0.3.0, and changed there. It has no NOTICE file.
- **The stand-ins for Eclipse Xtext,** `Pure` and `ToStringBuilder`, are not Xtext's code. They were written in the TLA+
  repository (`a69804ae4`), whose licence is MIT, and do nothing.

Every file in the jar was traced. Those of the other projects are the same bytes as in the jars that the release was
built from. The rest have a source of that name in the TLA+ repository at the commit above, which wasn't built again to
compare, or are written by the build itself: the manifest, and an empty `javamail.default.address.map`.
