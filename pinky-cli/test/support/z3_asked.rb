# frozen_string_literal: true

# Loaded with -r before pnk, so that the check leaves a file "asking" in the app's folder once the proof first asks Z3: a
# test can send Ctrl-C while Z3 runs (#461). It changes nothing else, and stops listening once Pinky's solver has loaded.
module Z3Asked
  def ask(...)
    File.write("asking", "") unless File.exist?("asking")
    super
  end
end

listening = TracePoint.new(:end) do |point|
  next unless point.self.name == "Pinky::Internal::Prover::Solver"

  point.self.prepend(Z3Asked)
  point.disable
end
listening.enable
