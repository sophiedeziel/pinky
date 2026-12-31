# frozen_string_literal: true

require_relative "connected"

# Desk has half of Mall::Leave, and a person changes something in Desk.tla.
module Half
  include Connected

  # Leave marks a till with a code, 2 is one that a till may not have, and ending the visit refuses it. Desk has no visits.
  MARKED = {
    "class TillClosed < Pinky::Event; end" => "class TillClosed < Pinky::Event; end\n  class TillMarked < Pinky::Event; field :code, Integer; end",
    "exposes :close_till, :check_till" => "exposes :close_till, :check_till, :mark_till",
    "  class Till < Pinky::Aggregate\n    evolve do\n      creates(TillOpened) { |_event| new }" =>
      "  class Till < Pinky::Aggregate\n    field :code, Integer, min: 0, max: 2\n    invariant(\"a till is never spoilt\", refusal: :spoilt, next: \"Stop.\") { |till| till.code <= 1 }\n" \
      "    evolve do\n      creates(TillOpened) { |_event| new(code: 0) }\n      on(TillMarked) { |till, event| till.with(code: event.code) }",
    "      on TillClosed, from: :open, to: :closed\n" => "      on TillClosed, from: :open, to: :closed\n      on TillMarked, from: :open, to: :open\n",
    "  class OpenTill < Pinky::Operation" =>
      "  class MarkTill < Pinky::Operation\n    changes Till\n    emits TillMarked\n    input { field :code, Integer, min: 0, max: 2 }\n    def decide(_till, input) = [TillMarked.new(code: input.code)]\n  end\n  class OpenTill < Pinky::Operation",
    "    emits Left\n" => "    emits Left\n    input { field :code, Integer, min: 0, max: 2 }\n    requires(\"the code is known\", refusal: :unknown, next: \"Ask.\") { |input| input.code <= 1 }\n",
    "    part Passes::CheckPass\n    part Desk::CheckTill\n" => "    part Desk::MarkTill\n"
  }.freeze

  def desk(changes, edits = {}) = exports("Passes::Pass", "Desk::Till", changes:, edits:)

  def edited(export, changes)
    at = export.tla.index("Mall_Leave(") || flunk("no half")
    changes.reduce(export.tla) { |all, (right, wrong)| (all[0...at] + all[at..].sub(right) { wrong }).tap { |changed| refute_equal all, changed, right.to_s } }
  end

  # Compares Desk.tla with the code, after these changes by hand.
  def compare(export, changes) = compare_text(edited(export, changes))

  def compare_text(text)
    reader = TLA::Reader.new(real_java, sany: TLA::SANY.new(real_java, tools: tools(real_java)))
    TLA::Connection.new(reader.read(write("spec/Desk.tla", text)), @apps.map { |name| Object.const_get(name) }, reader:).check(path("spec"))
  end
end
