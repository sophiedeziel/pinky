# frozen_string_literal: true

# Loaded with -r before pnk, so that the check says how far it is each time it could, not only after a few seconds: as on a
# busy machine, where those seconds pass before the proof asks Z3 (#503). It changes nothing else.
module ProgressAtOnce
  private

  def say = warn(yield)
end

listening = TracePoint.new(:end) do |point|
  next unless point.self.name == "Pinky::Internal::CLI::Check::Progress"

  point.self.prepend(ProgressAtOnce)
  point.disable
end
listening.enable
