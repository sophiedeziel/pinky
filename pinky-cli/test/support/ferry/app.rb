# frozen_string_literal: true

# Loads the whole app. The tests start here, and so does pnk.
require "pinky"

# Every file under app/, in the order they need to load.
Pinky.load_app(__dir__)
