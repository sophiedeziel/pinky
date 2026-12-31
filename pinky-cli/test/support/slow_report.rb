# frozen_string_literal: true

# Loaded with -r before pnk, so that the report of a check that passes waits a second after its first line, and leaves a
# file "printing" in the app's folder then: a test can send Ctrl-C while the report prints (#452).
module SlowReport
  def puts(*texts)
    text = texts.first
    return super unless texts.size == 1 && text.is_a?(String) && text.include?("The check passed") && !File.exist?("printing")

    first, rest = text.split("\n", 2)
    super(first)
    flush
    File.write("printing", "")
    sleep 1
    super(rest)
  end
end

IO.prepend(SlowReport)
