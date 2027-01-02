# frozen_string_literal: true

require "pinky/internal/proof"

# The apps whose levels LevelsTest and LevelsInTimeTest ask for.
module LevelsHelp
  # For the class too, since some of its constants are such an app.
  module Bank
    # An account whose balance is never negative, as in ProofTest. `rule` is the invariant's block and `accept` its
    # keywords, `name` the label's rule, and `more` adds to the aggregate.
    def bank(rule: proc { |a| a.balance >= 0 }, accept: {}, guard: proc { |a, i| i.amount <= a.balance }, exposes: %i[open deposit withdraw], more: nil)
      Module.new do
        extend Pinky::BoundedContext
        opened = const_set(:Opened, Class.new(Pinky::Event) { field :label, String })
        moved = const_set(:Moved, Class.new(Pinky::Event) { field :amount, Integer })
        account = const_set(:Account, Class.new(Pinky::Aggregate) {
          field :balance, Integer
          field :label, String
          invariant("the balance is never negative", refusal: :too_much, **accept, &rule)
          class_exec(&more) if more
          evolve do
            creates(opened) { |e| new(balance: 0, label: e.label) }
            on(moved) { |a, event| a.with(balance: a.balance + event.amount) }
          end
        })
        const_set(:Open, Class.new(Pinky::Operation) {
          creates account
          emits opened
          define_method(:decide) { |_input| [opened.new(label: "a")] }
        })
        const_set(:Deposit, Class.new(Pinky::Operation) {
          changes account
          emits moved
          input { field :amount, Integer, min: 1, max: 2 }
          define_method(:decide) { |_account, input| [moved.new(amount: input.amount)] }
        })
        const_set(:Withdraw, Class.new(Pinky::Operation) {
          changes account
          emits moved
          input { field :amount, Integer, min: 1 }
          requires("the account holds the amount", refusal: :too_much, &guard)
          define_method(:decide) { |_account, input| [moved.new(amount: -input.amount)] }
        })
        exposes(*exposes)
      end
    end
  end
  include Bank

  def levels(mod, **) = Pinky::Internal::Proof.run(mod, **).levels
  def level(mod, sentence = "the balance is never negative", **) = levels(mod, **).rules.find { |g| g.sentence == sentence }

  # A note that is only created, with a revision of 1. The block is its invariant.
  def notes(ensure_that: nil, revision: 1, title: nil, &predicate)
    Module.new do
      extend Pinky::BoundedContext
      exposes :write
      written = const_set(:Written, Class.new(Pinky::Event) { field :title, String })
      note = const_set(:Note, Class.new(Pinky::Aggregate) {
        field :title, String
        field :revision, Integer, **(revision > 1 ? { min: revision, max: revision } : {})
        invariant("the note is numbered", &predicate)
        evolve { creates(written) { |event| new(title: title || event.title, revision:) } }
      })
      const_set(:Write, Class.new(Pinky::Operation) {
        creates note
        emits written
        input { field :title, String }
        ensures("the note is as asked", &ensure_that) if ensure_that
        define_method(:decide) { |input| [written.new(title: input.title)] }
      })
    end
  end
end
