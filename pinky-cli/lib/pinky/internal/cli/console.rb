# frozen_string_literal: true

module Pinky
  module Internal
    module CLI
      # `pnk console`: a Ruby prompt with the app loaded, on an empty store.
      module Console
        def self.run(arguments)
          raise Failure.new("pnk console takes nothing after it.", "write pnk console.") if arguments.any?

          App.load
          puts "The app is loaded, on an empty store. What you do here is forgotten when you leave."
          # Loaded here, because it is slow and no other command needs it.
          require "irb"
          # escape: irb adds this method to Binding, and Ruby's own signatures leave it out.
          Pinky.from_empty { TOPLEVEL_BINDING.irb(show_code: false) } # steep:ignore NoMethod
        end
      end
    end
  end
end
