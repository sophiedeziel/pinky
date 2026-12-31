# frozen_string_literal: true

module Pinky
  module Internal
    # Runs TLC and SANY on an app's spec, with a Java that is there or that Pinky fetched (RFC 0016, "Java, for the checks
    # only"). Only the checks of an app that has a spec load this.
    #
    #   java = TLA::Java.find
    #   TLA::TLC.new(java).check("spec/Crossings.tla", config: "spec/Crossings.cfg", timeout: 600)
    #   TLA::Reader.new(java).read("spec/Crossings.tla").root.definitions
    module TLA
      # There is no answer about the spec: exit code 2 for a command (RFC 0016, "Which command fails, and when"). It is
      # never a pass, and it isn't a broken rule either.
      class NoAnswer < StandardError
        def initialize(problem, next_step)
          super("#{problem}\nNext: #{next_step}")
        end
      end
    end
  end
end

require_relative "tla/command"
require_relative "tla/java"
require_relative "tla/download"
require_relative "tla/runtime"
require_relative "tla/tools"
require_relative "tla/sany"
require_relative "tla/messages"
require_relative "tla/tlc"
require_relative "tla/spec"
require_relative "tla/xml"
require_relative "tla/expressions"
require_relative "tla/reader"
require_relative "tla/connection"
require_relative "tla/evaluator"
require_relative "tla/contents"
require_relative "tla/conformance/declared"
require_relative "tla/export"
require_relative "tla/build"
require_relative "tla/saved"
require_relative "tla/design"
