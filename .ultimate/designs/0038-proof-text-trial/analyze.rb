# analyze.rb LOG.jsonl OUTDIR : what each kind of proof text would cost, from the questions that one check sent Z3.
# Writes OUTDIR/smt/*.smt2 (option a), OUTDIR/log/*.prooflog (option b), OUTDIR/core/*.txt (option c), and prints counts.
require "json"
require "fileutils"
require "open3"

log, out = ARGV
rows = File.readlines(log).map { JSON.parse(_1) }
%w[smt log core legacy].each { FileUtils.mkdir_p(File.join(out, _1)) }

steps = rows.select { _1["kind"] == "step" }
asks = rows.select { _1["smt"] }
induction = asks.select { _1["kind"] == "induction" }
unsat = induction.select { _1["answer"] == "Unsatisfiable" }
# A question that is asked again with the same text is saved once.
unique = unsat.uniq { _1["smt"] }

def z3(*args, input: nil)
  t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  o, s = Open3.capture2e("z3", *args, stdin_data: input.to_s)
  [o, s.exitstatus, Process.clock_gettime(Process::CLOCK_MONOTONIC) - t]
end

def role(where, index, asserts)
  return "a limit of the input (Pinky)" if where.include?("cli/check.rb") || where.empty? || where == "Pinky"
  last = asserts.size - 1
  return "the rule, broken after the call (#{where})" if index == last
  "what the code asked (#{where})"
end

stats = Hash.new(0)
sizes = Hash.new(0)
times = Hash.new(0.0)
checker = Hash.new(0)
cores = []
unique.each_with_index do |r, i|
  name = format("%04d-%s", i + 1, r["operation"].to_s.gsub("::", "-"))
  body = r["smt"].sub("(reset)\n", "")
  header = "; #{r["operation"]} keeps \"#{r["rule"]}\"#{r["status"].to_s.empty? ? "" : " from #{r["status"]}"}. z3 answers unsat.\n"
  file = File.join(out, "smt", "#{name}.smt2")
  File.write(file, header + body + "\n")
  sizes[:a] += File.size(file)
  o, _, dt = z3(file)
  stats[:a_rerun_unsat] += 1 if o.strip == "unsat"
  times[:a] += dt

  o, _, dt = z3("-in", input: "(set-logic ALL)\n" + body.sub("(check-sat-using (then simplify solve-eqs smt))", "(check-sat)"))
  stats[:a_plain_unsat] += 1 if o.strip == "unsat"
  times[:a_plain] += dt
  plain = body.sub("(check-sat-using (then simplify solve-eqs smt))", "(check-sat)")
  # b: Z3's proof log from its new core, then Z3's own checker on it.
  plog = File.join(out, "log", "#{name}.prooflog")
  o, _, dt = z3("sat.euf=true", "solver.proof.log=#{plog}", "-in", input: plain)
  stats[:b_unsat] += 1 if o.strip == "unsat"
  times[:b_make] += dt
  if File.exist?(plog)
    sizes[:b] += File.size(plog)
    o, _, dt = z3(plog)
    times[:b_check] += dt
    o.scan(/\(proofs ([^)]*)\)/).last&.first.to_s.scan(/([+-])(\S+) (\d+)/).each { |sign, rule, n| checker["#{sign}#{rule}"] += n.to_i }
    stats[:b_smt_fallback] += 1 if o.include?("verified-smt") || o.include?("-smt")
  end
  # b, the older form: (get-proof).
  o, _, dt = z3("-in", input: "(set-option :produce-proofs true)\n#{plain}\n(get-proof)\n")
  File.write(File.join(out, "legacy", "#{name}.proof"), o)
  sizes[:b_legacy] += o.bytesize
  times[:b_legacy] += dt

  # c: the unsat core, with each assertion named by where the walk asked it.
  asserts = body.lines.grep(/\A\(assert /)
  where = r["where"] || []
  named = body.lines.map do |line|
    next line unless line.start_with?("(assert ")
    k = asserts.index(line)
    "(assert (! #{line.strip.delete_prefix("(assert ").delete_suffix(")")} :named a#{k}))\n"
  end.join.sub("(check-sat-using (then simplify solve-eqs smt))", "(check-sat)\n(get-unsat-core)")
  o, _, dt = z3("-in", input: "(set-option :produce-unsat-cores true)\n#{named}")
  times[:c] += dt
  used = o.lines.drop(1).join.scan(/a(\d+)/).flatten.map(&:to_i)
  lines = asserts.each_with_index.map do |a, k|
    "#{used.include?(k) ? "needed " : "unused "} #{role(where[k].to_s, k, asserts)}: #{a.strip}"
  end
  text = header + lines.join("\n") + "\n"
  File.write(File.join(out, "core", "#{name}.txt"), text)
  sizes[:c] += text.bytesize
  cores << [asserts.size, used.size]
  decls = body.lines.grep_v(/\A\(assert /).reject { _1.start_with?("(check-sat") }
  kept = asserts.dup
  t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  asserts.each do |a|
    o, = z3("-in", input: (decls + (kept - [a]) + ["(check-sat)\n"]).join)
    kept.delete(a) if o.strip == "unsat"
    stats[:c_deletion_questions] += 1
  end
  times[:c_deletion] += Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
  stats[:c_deletion_kept] += kept.size
  stats[:c_core_differs] += 1 unless kept.map { asserts.index(_1) }.sort == used.sort
end

per_step = steps.group_by { _1["questions"].to_i.zero? ? :none : :some }
puts "steps (operation x rule x status): #{steps.size}; with no induction question: #{per_step.fetch(:none, []).size}; " \
     "paths: #{steps.sum { _1["paths"].to_i }}"
puts "questions to Z3: #{asks.size} (#{asks.sum { _1["seconds"] }.round(2)} s); of the induction: #{induction.size}, " \
     "#{unsat.size} unsat (#{unique.size} different), #{induction.count { _1["answer"] == "Satisfiable" }} sat, " \
     "#{induction.count { _1["answer"] == "Unsettled" }} unsettled"
puts "by kind: " + asks.group_by { _1["kind"] }.map { |k, v| "#{k} #{v.size}" }.join(", ")
puts "a. SMT-LIB files: #{unique.size}, #{sizes[:a]} bytes, rerun #{stats[:a_rerun_unsat]} unsat in #{times[:a].round(2)} s; with plain check-sat and the rlimit: #{stats[:a_plain_unsat]} unsat in #{times[:a_plain].round(2)} s"
puts "b. proof logs: #{stats[:b_unsat]} unsat, #{sizes[:b]} bytes, made in #{times[:b_make].round(2)} s, " \
     "checked by z3 in #{times[:b_check].round(2)} s; steps #{checker.inspect}; with an SMT fallback: #{stats[:b_smt_fallback]}"
puts "b. (get-proof): #{sizes[:b_legacy]} bytes in #{times[:b_legacy].round(2)} s"
puts "c. cores: #{sizes[:c]} bytes in #{times[:c].round(2)} s; assertions #{cores.sum(&:first)}, needed #{cores.sum(&:last)}; by leaving out one line at a time: #{stats[:c_deletion_questions]} questions in #{times[:c_deletion].round(2)} s, #{stats[:c_deletion_kept]} needed, differs from Z3's core in #{stats[:c_core_differs]}"
