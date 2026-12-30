# frozen_string_literal: true

# The program that LoadedPnk starts: loads what pnk loads, then forks once for each run that it is asked for, and answers with
# the exit code. It never runs anything of an app itself. Nothing else is required here, and no thread, at_exit or constant is
# made, since the check looks at every object of its process.
require "pinky-cli"

asked = IO.for_fd(3)
told = IO.for_fd(4)
told.sync = true
request = nil
loop do
  # The end of the pipe is the end of the test file, however it ended.
  request = asked.eof? ? exit!(0) : Marshal.load(asked)
  pid = fork or break
  Marshal.dump(Process.wait2(pid).last.exitstatus, told)
end

# From here on it is the fork.
[asked, told].each(&:close)
$stdin.reopen(File::NULL)
$stdout.reopen(request[:out], "w")
$stderr.reopen(request[:err], "w")
$stderr.sync = true
ENV.replace(request[:env])
Dir.chdir(request[:folder])
ARGV.replace(request[:arguments])
$0 = request[:program]
asked = told = request = nil
load $0
