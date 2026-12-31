# frozen_string_literal: true

# Loaded with -r before pnk, so that a check that passes waits a second once it has put its first contract in place, and
# leaves a file "writing" in the app's folder then: a test can send Ctrl-C while the contracts are written (#420).
module SlowWrites
  def rename(from, to)
    super.tap do
      if File.basename(File.dirname(to)) == "contracts" && !File.exist?("writing")
        File.write("writing", "")
        sleep 1
      end
    end
  end
end

File.singleton_class.prepend(SlowWrites)
