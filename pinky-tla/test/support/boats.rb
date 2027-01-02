# frozen_string_literal: true

# What the actions of support/specs/Values.tla are compared with.
module Boats
  extend Pinky::BoundedContext

  class Sailed < Pinky::Event
    field :capacity, Integer
    field :name, String
    field :captain, Pinky::Id
  end

  class Boarded < Pinky::Event
    field :people, Integer
  end

  class Renamed < Pinky::Event
    field :name, String
  end

  class Left < Pinky::Event; end

  class Boat < Pinky::Aggregate
    field :aboard, Integer, min: 0
    field :capacity, Integer, min: 1
    field :name, String
    field :captain, Pinky::Id
    invariant("never more aboard than its capacity", refusal: :full) { |boat| boat.aboard <= boat.capacity }
    machine :status, refusal: :not_boarding do
      on Sailed, to: :boarding
      on Boarded, from: :boarding
      on Renamed, from: :boarding
      on Renamed, from: :left
      on Left, from: :boarding, to: :left
    end
    evolve do
      creates(Sailed) { |event| new(aboard: 0, capacity: event.capacity, name: event.name, captain: event.captain) }
      on(Boarded) { |boat, event| boat.with(aboard: boat.aboard + event.people) }
      on(Renamed) { |boat, event| boat.with(name: event.name) }
      on Left
    end
  end

  class Board < Pinky::Operation
    changes Boat
    emits Boarded
    input { field :people, Integer, min: 1, max: 20 }
    requires("there is room", refusal: :full) { |boat, input| boat.aboard + input.people <= boat.capacity }
    def decide(_boat, input) = [Boarded.new(people: input.people)]
  end

  class Rename < Pinky::Operation
    changes Boat
    emits Renamed
    input { field :name, String }
    requires("the name isn't blank", refusal: :blank) { |_, input| !input.name.strip.match?(/\A[[:space:]]*\z/) }
    requires("it is another name", refusal: :same_name) { |boat, input| input.name != boat.name }
    def decide(_boat, input) = [Renamed.new(name: input.name)]
  end

  class Sail < Pinky::Operation
    creates Boat
    emits Sailed
    input do
      field :capacity, Integer, min: 1, max: 500
      field :name, String
      field :captain, Pinky::Id
    end
    requires("the name isn't blank", refusal: :blank) { |input| !input.name.strip.match?(/\A[[:space:]]*\z/) }
    def decide(input) = [Sailed.new(capacity: input.capacity, name: input.name, captain: input.captain)]
  end

  class Leave < Pinky::Operation
    changes Boat
    emits Left
    def decide(_boat, _input) = [Left.new]
  end

  # Nobody gets through.
  class Shut < Pinky::Operation
    changes Boat
    emits Boarded
    input { field :people, Integer, min: 1, max: 20 }
    requires("it is open", refusal: :shut) { |_boat, _input| false }
    def decide(_boat, input) = [Boarded.new(people: input.people)]
  end

  # Board without its guard, so some calls break the rule of Boat, and production raises.
  class Overfill < Pinky::Operation
    changes Boat
    emits Boarded
    input { field :people, Integer, min: 1, max: 20 }
    def decide(_boat, input) = [Boarded.new(people: input.people)]
  end

  exposes :board, :rename, :sail, :leave
end
