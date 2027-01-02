# Runs pnk check's own planning and checks on the app in the current folder, with each app's pinky.yml, leaving out
# printfarm's Printers (over an hour, #220). The logger (RUBYOPT) writes every Z3 question to $Z3LOG.
require "pinky-cli"
check = Pinky::Internal::CLI::Check
check.load_app
planned = check.planned(nil).reject { |one| one.together.any? { |mod| mod.name == "Printers" } }
t = Process.clock_gettime(Process::CLOCK_MONOTONIC)
checked = check.results(planned)
wall = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t
rules = checked.flat_map { |one| one.levels.rules.map { |g| [one.together.map(&:name).join(","), g.on.name, g.sentence, g.level] } }
File.write(ENV.fetch("Z3LOG").sub(/\.jsonl\z/, ".rules.json"), JSON.generate(rules:, wall:))
puts "#{rules.size} rules, #{rules.count { _1[3] == :proved }} proved, #{wall.round(1)} s"
