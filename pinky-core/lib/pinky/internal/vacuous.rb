# frozen_string_literal: true

module Pinky
  module Internal
    # One way a check checks nothing (RFC 0007, "Checks that check nothing", #26). `on` is the aggregate or the
    # operation, and `subject` the rule, guard, machine or status concerned, or nil. `evidence` says whether it was shown
    # to be impossible or only never seen within the bounds. A program reads `what` and `evidence`; `message` is for a
    # person.
    Vacuous = Data.define(:what, :on, :subject, :evidence, :message)

    # The prover finds the first three, and the search the others.
    Vacuous::WHAT = %i[never_passes always_true contradictory never_created never_reached never_accepted never_refuses never_moves].freeze

    Vacuous::EVIDENCE = %i[shown_impossible never_seen].freeze
  end
end
