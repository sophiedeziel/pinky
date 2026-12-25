# frozen_string_literal: true

require "objspace"
require "set"

module Pinky
  module Internal
    module Prover
      # Watches the app's code during a walk, for what would give a wrong answer without asking the unknown value.
      #
      # - Some of Ruby's own methods want a real Integer, and raise a TypeError for what stands for one. The code could
      #   rescue it and go on, so the walk is told as it is raised. A TypeError that the code raises itself is its own.
      # - A Hash with `compare_by_identity` looks for the object itself. It never finds what stands for a value, where it
      #   might find the value, and asks nothing. So using one stops the walk.
      # - A method taken from Kernel and bound to a value sees what stands for it, so that stops the walk too.
      # - What runs in another thread, process or Ractor is out of the walk's sight, so starting one stops the walk.
      class Watch
        STARTS = {
          new: [Thread.singleton_class],
          start: [Thread.singleton_class],
          fork: [Thread.singleton_class, Process.singleton_class, Kernel, Kernel.singleton_class]
        }.freeze
        BINDS = %i[bind bind_call].freeze
        RAISES = %i[raise fail].freeze
        KERNEL = [Kernel, Kernel.singleton_class].freeze
        EXCEPTION = [Exception, Exception.singleton_class].freeze
        PURE = "take it out: decide, evolve, guards and rules are pure"
        private_constant :BINDS, :PURE, :STARTS, :RAISES, :KERNEL, :EXCEPTION

        # A NoTranslation when a Hash with `compare_by_identity` was turned into a proc, or nil. Ruby calls such a proc without
        # saying so, and it may have been made before the walk, so every proc is looked at.
        def self.hidden_lookup
          return unless lookup_as_proc?

          GC.start # One that nothing refers to any more does no harm.
          return unless lookup_as_proc?

          NoTranslation.new(reason: "a Hash with compare_by_identity was turned into a proc, and calls to it can't be seen",
                            next_step: "use a Hash without compare_by_identity", location: "an unknown place")
        end

        def self.lookup_as_proc?
          ObjectSpace.each_object(Proc).any? do |code|
            code.lambda? && code.source_location.nil? && kept_by(code).any? { |kept| Hash === kept && kept.compare_by_identity? }
          end
        end

        # What Ruby's own part of the proc refers to.
        def self.kept_by(code)
          inside = ObjectSpace.reachable_objects_from(code) || []
          # escape: Ruby's own signatures leave the constant out.
          inside.grep(ObjectSpace::InternalObjectWrapper).flat_map { |part| ObjectSpace.reachable_objects_from(part) || [] } # steep:ignore UnknownConstant
        end
        private_class_method :lookup_as_proc?, :kept_by

        def initialize
          @walk = nil
          @thread = Thread.current
          @raising_at = nil
        end

        # Watches for as long as the block runs. Once for all the walks, because it is slow to start.
        def open(&walks)
          calls = TracePoint.new(:c_call) { |event| called(event) }
          ractors = TracePoint.new(:call) { @walk&.stop("it starts a Ractor", next_step: PURE) }
          # In every thread: the code can hand a value to one that was already running.
          errors = TracePoint.new(:raise) { |event| raised(event.raised_exception) }

          errors.enable(target_thread: nil) do
            ractors.enable(target: Ractor.method(:new)) { calls.enable(&walks) }
          end
        end

        # Runs the code of one walk.
        def over(walk)
          @walk = walk
          @raising_at = nil
          yield
        ensure
          @walk = nil
        end

        private

        def called(event)
          walk = @walk or return

          name = event.method_id
          owner = event.defined_class
          walk.stop("it starts a thread or a process", next_step: PURE) if STARTS[name]&.include?(owner)
          walk.stop("it takes a method from a class to call it on something else", next_step: "call the method by its name") if BINDS.include?(name) && owner == UnboundMethod
          walk.stop("it looks something up by identity", next_step: "use a Hash without compare_by_identity") if by_identity?(event.self)

          if RAISES.include?(name) && KERNEL.include?(owner)
            @raising_at = depth
          elsif !EXCEPTION.include?(owner) # `raise` makes its exception before raising it
            @raising_at = nil
          end
        end

        def by_identity?(object)
          case object
          when Hash, Set then object.compare_by_identity?
          when ObjectSpace::WeakMap then true
          else false
          end
        end

        def raised(error)
          walk = @walk or return

          here = Thread.current.equal?(@thread)
          by_the_code = here && @raising_at == depth
          @raising_at = nil if here

          walk.note_stopped(error) if here && error.instance_of?(Walk::Stopped)
          return if by_the_code || !error.instance_of?(TypeError)

          walk.note("Ruby raises a TypeError, maybe only for an unknown value (#{error.message})")
        end

        # Tells `raise` in the code from an error inside the exception that it makes.
        def depth = caller_locations.size
      end

      # Ruby's `dig` goes from one collection into the next without a call that could be watched, unless there is another
      # `dig` to call. This one does what Ruby's does.
      module WatchedDig
        def dig(...) = super
      end

      Hash.prepend(WatchedDig)
    end
  end
end
