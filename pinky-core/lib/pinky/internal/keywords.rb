# frozen_string_literal: true

module Pinky
  module Internal
    # A misspelled keyword in the body of a Pinky class or module, or in a block of that body such as `input`: Pinky
    # names the keyword that was most likely meant. Any other call that isn't defined stays Ruby's own error. What takes
    # keywords names them in `pinky_keywords`, and how Ruby calls its body in `pinky_body`.
    module Keywords
      # Whether Ruby's errors take back the places they give, without which they lose the excerpt of the line.
      KEEPS_LOCATIONS = RUBY_VERSION >= "3.4"
      # Pinky's own files. One of them may have passed the call on, as Pinky::Module does.
      OWN = "#{File.dirname(__dir__.to_s)}/".freeze
      private_constant :KEEPS_LOCATIONS, :OWN

      private

      def pinky_keywords = []

      def pinky_body = "<class:"

      def method_missing(name, ...)
        passed_on = caller_locations(1).to_a.take_while { |place| place.path.to_s.start_with?(OWN) }.size
        line = caller_locations(passed_on + 1, 1)&.first
        meant = Names.closest(name, pinky_keywords) if line && pinky_declaring?(line)
        if meant
          # Raised from the app's line, and without a cause, which Ruby would print after this message.
          raise ArgumentError, "#{self} has no keyword #{name}, at #{line&.path}:#{line&.lineno}. Did you mean #{meant}?\n" \
                               "Next: write #{meant}.", caller(passed_on + 1), cause: nil
        end

        begin
          # escape: every object has a method_missing, but Ruby's own signatures leave it out.
          super # steep:ignore UnexpectedSuper
        rescue NameError => e
          # Ruby's own error, as if Pinky weren't there: from the line that made the call, not from this one.
          places = KEEPS_LOCATIONS ? e.backtrace_locations : e.backtrace
          # escape: Ruby's own signature of set_backtrace leaves out the places of Ruby 3.4.
          e.set_backtrace(_ = places&.drop(passed_on + 1))
          raise
        end
      end

      # Whether `line` is in a body that is running now, or in a block of it, such as `input`'s. A guard's block has
      # the label of the body it is written in too, but it runs later, when the body is done.
      def pinky_declaring?(line)
        body = line.base_label
        return false unless body&.start_with?(pinky_body)

        caller_locations.to_a.any? { |place| place.label == body }
      end
    end
  end
end
