# frozen_string_literal: true

source "https://rubygems.org"

# Each in a group of its own name, so that rake alone can load one without the others.
gem "pinky-core", path: "pinky-core", group: "pinky-core"
gem "pinky-cli", path: "pinky-cli", group: "pinky-cli"
gem "pinky-tla", path: "pinky-tla", group: "pinky-tla"

gem "minitest"
gem "rake"

# rake types (RFC 0010). Pinned exactly: a new version can find new errors in unchanged code.
gem "rbs", "4.4.0", require: false
gem "steep", "2.2.0", require: false
