# frozen_string_literal: true

require "pinky"
# First, so that it notes every library that pnk loads for itself.
require_relative "pinky/internal/cli/libraries"
require_relative "pinky/internal/signatures"
require_relative "pinky/internal/contract"
require_relative "pinky/internal/cli"
