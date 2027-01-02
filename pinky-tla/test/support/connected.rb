# frozen_string_literal: true

require_relative "exported"

# A small app whose modules use each other's specs, and its exports, each beside those that it uses.
module Connected
  include Exported

  # Mall uses Desk and Passes, and Desk uses Passes. A pass has rides, and Passes sells more of them by itself.
  APP = <<~RUBY
    module Passes
      extend Pinky::BoundedContext
      exposes :top_up
      exposes :sell_pass, :use_ride, :check_pass, to: :flows
      class PassSold < Pinky::Event; end
      class RideUsed < Pinky::Event; end
      class ToppedUp < Pinky::Event; field :rides, Integer; end
      class Pass < Pinky::Aggregate
        field :rides, Integer
        invariant("a pass never has fewer than zero rides", refusal: :no_rides, next: "Top it up.") { |pass| pass.rides >= 0 }
        evolve do
          creates(PassSold) { |_event| new(rides: 1) }
          on(RideUsed) { |pass, _event| pass.with(rides: pass.rides - 1) }
          on(ToppedUp) { |pass, event| pass.with(rides: pass.rides + event.rides) }
        end
      end
      class SellPass < Pinky::Operation
        creates Pass
        emits PassSold
        def decide(_input) = [PassSold.new]
      end
      class UseRide < Pinky::Operation
        changes Pass
        emits RideUsed
        requires("the pass has a ride", refusal: :no_rides, next: "Top it up.") { |pass, _input| pass.rides > 0 }
        def decide(_pass, _input) = [RideUsed.new]
      end
      class CheckPass < Pinky::Operation
        reads Pass
        answers :rides
      end
      class TopUp < Pinky::Operation
        changes Pass
        emits ToppedUp
        input { field :rides, Integer, min: 1, max: 50_000 }
        def decide(_pass, input) = [ToppedUp.new(rides: input.rides)]
      end
    end
    module Desk
      extend Pinky::BoundedContext
      exposes :sell, :ride
      exposes :close_till, :check_till, to: :flows
      class TillOpened < Pinky::Event; end
      class TillClosed < Pinky::Event; end
      class Till < Pinky::Aggregate
        evolve do
          creates(TillOpened) { |_event| new }
          on TillClosed
        end
        machine(:status, refusal: :closed, next: "Open another one.") do
          on TillOpened, to: :open
          on TillClosed, from: :open, to: :closed
        end
      end
      class OpenTill < Pinky::Operation
        creates Till
        emits TillOpened
        def decide(_input) = [TillOpened.new]
      end
      class CloseTill < Pinky::Operation
        changes Till
        emits TillClosed
        def decide(_till, _input) = [TillClosed.new]
      end
      class CheckTill < Pinky::Operation
        reads Till
        answers :status
      end
      class Sell < Pinky::Flow
        part OpenTill
        part Passes::SellPass
      end
      class Ride < Pinky::Flow
        part CloseTill
        part Passes::UseRide
      end
    end
    module Mall
      extend Pinky::BoundedContext
      exposes :leave
      class Left < Pinky::Event; end
      class Visit < Pinky::Aggregate
        evolve { creates(Left) { |_event| new } }
        machine(:status, refusal: :gone, next: "Pick another one.") { on Left, to: :over }
      end
      class EndVisit < Pinky::Operation
        creates Visit
        emits Left
        def decide(_input) = [Left.new]
      end
      class Leave < Pinky::Flow
        part EndVisit
        part Passes::CheckPass
        part Desk::CheckTill
      end
    end
  RUBY

  # A pass has a name that the prover can't follow, rides from 10 up, and what it is about: an id of any kind. Passes also has holders, which
  # no other module touches.
  RICH = {
    "class PassSold < Pinky::Event; end" => "class PassSold < Pinky::Event; field :name, String; field :about_id, Pinky::Id; end\n  class Welcomed < Pinky::Event; end",
    "exposes :top_up\n" => "exposes :top_up, :welcome\n",
    "    field :rides, Integer\n    invariant" => "    field :rides, Integer\n    field :name, String\n    field :about_id, Pinky::Id\n    invariant(\"a pass has a name\", refusal: :no_name, next: \"Type one.\") { |pass| pass.name.length.between?(1, 80) }\n    invariant",
    "class ToppedUp < Pinky::Event; field :rides, Integer; end" => "class ToppedUp < Pinky::Event; field :rides, Integer; field :about_id, Pinky::Id; end",
    "{ |_event| new(rides: 1) }" => "{ |event| new(rides: 1, name: event.name, about_id: event.about_id) }",
    "pass.with(rides: pass.rides + event.rides)" => "pass.with(rides: pass.rides + event.rides, about_id: event.about_id)",
    "    def decide(_input) = [PassSold.new]" => "    input { field :name, String; field :about_id, Pinky::Id }\n    def decide(input) = [PassSold.new(name: input.name.strip, about_id: input.about_id)]",
    "input { field :rides, Integer, min: 1, max: 50_000 }" => "input { field :rides, Integer, min: 10, max: 50_000; field :about_id, Pinky::Id }",
    "[ToppedUp.new(rides: input.rides)]" => "[ToppedUp.new(rides: input.rides, about_id: input.about_id)]",
    "  class CheckPass < Pinky::Operation" => <<~RUBY.gsub(/^(?=.)/, "  ").chomp,
      class Holder < Pinky::Aggregate
        evolve { creates(Welcomed) { |_event| new } }
        machine(:status, refusal: :gone, next: "Pick another one.") { on Welcomed, to: :here }
        invariant("a holder is here", refusal: :gone, next: "Pick another one.") { |holder| holder.status == :here }
      end
      class MakeHolder < Pinky::Operation
        creates Holder
        emits Welcomed
        def decide(_input) = [Welcomed.new]
      end
      class CheckPass < Pinky::Operation
    RUBY
    "  class TopUp < Pinky::Operation" => "  class Welcome < Pinky::Flow\n    part MakeHolder\n    part CheckPass\n  end\n  class TopUp < Pinky::Operation"
  }.freeze

  # Each spec after those that it uses, in spec/. `edits` change a file by hand once it is there.
  def exports(*names, source: APP, changes: {}, edits: {}, per_kind: 1)
    modules = app(source, changes)
    names.map do |name|
      home, short = name.split("::")
      export = TLA::Export.of(Object.const_get(home).const_get(short), modules, folder: @folder, specs: ["spec"], bounds: Pinky::Internal::Search::BOUNDS.with(per_kind:))
      { "tla" => export.tla, "cfg" => export.cfg }.each do |type, text|
        edits.fetch("#{home}.#{type}", {}).each { |right, wrong| text = text.gsub(right) { wrong }.tap { |changed| refute_equal text, changed, right.to_s } }
        write("spec/#{home}.#{type}", text)
      end
      export
    end.last
  end

  def check(export, steps: 4) = broken(real_java, export, steps:)
end
