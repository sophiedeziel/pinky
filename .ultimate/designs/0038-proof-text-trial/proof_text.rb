# proof_text.rb LOG.jsonl APP_DIR OUT_DIR : a trial of RFC 0038's proof text, made from one check's questions (log_z3.rb).
# For each module: OUT_DIR/<module>.smt2, every question that a proved rule rests on, once each, which plain z3 reruns,
# and OUT_DIR/<module>.md, why each proved rule holds. The needed lines are found by leaving out one line at a time, in
# order, and asking again. Rules that aren't proved are listed with their level (from the .rules.json of run_app.rb).
require "json"
require "open3"

log, app, out = ARGV
rows = File.readlines(log).map { JSON.parse(_1) }
levels_file = log.sub(/\.jsonl\z/, ".rules.json")
levels = File.exist?(levels_file) ? JSON.parse(File.read(levels_file))["rules"].to_h { |_, on, s, l| [s, l] } : {}
Dir.mkdir(out) unless Dir.exist?(out)

def unsat?(lines, decls)
  o, = Open3.capture2e("z3", "-in", stdin_data: (decls + lines + ["(check-sat)"]).join("\n"))
  o.strip == "unsat"
end

# The sentence of the guard or rule whose block holds this line, with its file and line.
def guard(app, where)
  file, line = where.split(":")
  path = Dir[File.join(app, "app", "**", file)].first or return where
  lines = File.readlines(path)
  i = line.to_i - 1
  i -= 1 while i >= 0 && lines[i] !~ /(requires|invariant|ensures)\("/
  at = "#{path.delete_prefix(app + "/")}:#{line}"
  i < 0 ? at : "\"#{lines[i][/\("([^"]+)"/, 1]}\", #{at}"
end

def label(app, where, a, last)
  w = where.to_s
  if w.include?("cli/check.rb") || w.empty?
    if (m = a.match(/\(assert \(not \(< \|unknown input ([^|]+)\| (\d+)\)\)\)/)) then "the limit of the input: #{m[1]} is at least #{m[2]}"
    elsif (m = a.match(/\(assert \(not \(< (\d+) \|unknown input ([^|]+)\|\)\)\)/)) then "the limit of the input: #{m[2]} is at most #{m[1]}"
    elsif (m = a.match(/\(assert \(not \(< \|unknown (?:state|before|after) ([^|]+)\| 0\)\)\)/)) then "what Pinky knows of every #{m[1]}: it is never below 0"
    else "what Pinky knows"
    end
  elsif last then "the rule is broken after the call (#{guard(app, w)})"
  elsif w.start_with?("aggregates/") then "a rule holds before the call (#{guard(app, w)})"
  else "the guard or the code (#{guard(app, w)})"
  end
end

pending = []
steps = []
rows.each do |r|
  case r["kind"]
  when "induction" then pending << r
  when "step" then steps << [r, pending]; pending = []
  end
end

steps.group_by { |r, _| r["operation"].split("::").first }.each do |mod, list|
  smt = ["; The proof of the rules of #{mod}, written by pnk check, from the code as it was then.",
         "; Each question must answer unsat: no values make all of its lines hold."]
  md = ["# Why the rules of #{mod} hold", "", "Written by pnk check, from the code as it was then. " \
        "Run it again with: z3 proofs/#{mod.downcase}.smt2", ""]
  numbers = {}
  list.group_by { |r, _| r["rule"] }.each do |rule, rule_steps|
    level = levels[rule] || "proved"
    md << "## #{rule}: #{level}" << ""
    next md << "Not proved, so it has no proof text." << "" unless level.to_s == "proved"

    silent = []
    rule_steps.each do |r, questions|
      name = r["operation"] + (r["status"].to_s.empty? ? "" : ", from #{r["status"]}")
      next silent << "#{name} (#{r["paths"]} paths)" if questions.empty?

      questions.select { _1["answer"] == "Unsatisfiable" }.each do |q|
        body = q["smt"].lines.map(&:chomp).reject { _1 == "(reset)" || _1.start_with?("(check-sat") }
        decls = body.grep_v(/\A\(assert /)
        asserts = body.grep(/\A\(assert /)
        labels = asserts.each_index.map { |k| label(app, q["where"][k], asserts[k], k == asserts.size - 1) }
        key = q["smt"]
        unless numbers[key]
          # Z3's own core first, then one line at a time out of it, so that what is left is needed.
          named = asserts.each_with_index.map { |a, k| "(assert (! #{a.delete_prefix("(assert ").delete_suffix(")")} :named a#{k}))" }
          o, = Open3.capture2e("z3", "-in", stdin_data: (["(set-option :produce-unsat-cores true)"] + decls + named + ["(check-sat)", "(get-unsat-core)"]).join("\n"))
          core = o.lines.drop(1).join.scan(/a(\d+)/).flatten.map(&:to_i)
          kept = core.empty? ? asserts.dup : core.sort.map { asserts[_1] }
          kept.dup.each { |a| kept.delete(a) if unsat?(kept - [a], decls) }
          numbers[key] = [numbers.size + 1, asserts.each_index.select { kept.include?(asserts[_1]) }]
          smt << "" << "(reset)" << "(echo \"#{numbers[key][0]}. #{name} keeps \"\"#{rule}\"\":\")" << "(set-logic ALL)"
          body.each do |line|
            k = asserts.index(line)
            smt << "; #{labels[k]}#{numbers[key][1].include?(k) ? "" : ", not needed"}" if k
            smt << line
          end
          smt << "(check-sat)"
        end
        num, needed = numbers[key]
        because = needed[0..-2].map { labels[_1] }
        md << "- #{name} keeps it#{because.empty? ? ", whatever the values" : ", because of: #{because.join("; ")}"}. Question #{num}."
      end
    end
    md << "- With no question to Z3: #{silent.join(", ")}." unless silent.empty?
    md << ""
  end
  File.write(File.join(out, "#{mod.downcase}.smt2"), smt.join("\n") + "\n")
  File.write(File.join(out, "#{mod.downcase}.md"), md.join("\n"))
end
