# The trial of RFC 0038

Throwaway scripts that measured what proof text would cost, on copies of the apps. Nothing in Pinky loads them.

- `log_z3.rb`, loaded with `RUBYOPT=-r`, writes every question that the prover asks Z3 to `$Z3LOG` (JSON lines): what it
  was about, the answer, the seconds, the SMT-LIB text, and for each line the app's file and line where the walk asked it.
  It also writes each step's paths and number of questions.
- `measure.sh PINKY_DIR OUT_DIR APP...` copies each app of `~/dev` (`git archive HEAD`), points it at `PINKY_DIR`, and runs
  `run_app.rb` with the logger: the app's own `pinky.yml`, without the print farm's `Printers`.
- `analyze.rb LOG OUT` counts the steps and questions, and tries options a, b and c of the RFC on each question.
- `proof_text.rb LOG APP OUT` writes the trial's `proofs/<module>.smt2` and `.md`. Its labels guess where a line comes from
  by its place in the question; the build takes them from the prover instead.

For an example app: `cd examples/concert-tickets && Z3LOG=/some/file.jsonl RUBYOPT=-r$PWD/../../.ultimate/designs/0038-proof-text-trial/log_z3.rb bundle exec pnk check`.
