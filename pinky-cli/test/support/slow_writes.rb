# frozen_string_literal: true

# Loaded with -r before pnk, so that a check that passes waits a second once it has put its first file in the folder
# SLOW_FOLDER in place (contracts, or pinky for sig/pinky), and leaves a file "writing" in the app's folder then: a test can
# send Ctrl-C while the files are written (#420, #452).
module SlowWrites
  FOLDER = ENV.fetch("SLOW_FOLDER", "contracts")

  def rename(from, to)
    super.tap do
      if File.basename(File.dirname(to)) == FOLDER && !File.exist?("writing")
        File.write("writing", "")
        sleep 1
      end
    end
  end
end

File.singleton_class.prepend(SlowWrites)
