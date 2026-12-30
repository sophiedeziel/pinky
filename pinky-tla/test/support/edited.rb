# frozen_string_literal: true

require_relative "connected"

# A person changed the other spec by hand, or its .cfg. The export takes all of it, or refuses it with its file: what it skipped would be
# missed by nobody. Each edit comes with its right twin.
module Edited
  include Connected

  RULES = "INVARIANTS\n  Fields\n  Pass_1\n"
  HALVES = "What other modules do is here from the code, or from their own specs. What these lines say of it isn't used or checked here:"

  def desk(tla: {}, cfg: {}, changes: {}) = exports("Passes::Pass", "Desk::Till", changes:, edits: { "Passes.tla" => tla, "Passes.cfg" => cfg })

  # What an export says of the other spec, without the lines about its half of a flow, which every app here has.
  def notes(export) = export.notes.take_while { |note| note != HALVES }
end
