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
      # - What runs in another process or Ractor is out of the walk's sight, so starting one, or handing it a value, stops the
      #   walk. So does starting another program (#416): what it answers comes from outside the app (RFC 0007). Pinky's own,
      #   such as Z3, don't count.
      # - A thread that was already running can be handed a value too, through a Queue or any object that both know. So the
      #   answers above are looked for in every thread. Waiting for another thread stops the walk as well: what it answers
      #   depends on more than the values.
      # - Ruby's own `eql?`, `equal?` and `===`, and the `==` of any object, answer "no" for what stands for a value, and ask
      #   nothing. The prover replaces them where Integer and String have them. An alias or a copy of one, on a subclass or on
      #   one object, gets past that, so calling it stops the walk (#337).
      # - What changes Integer, String or an id while the code runs can be undone, or dropped, before anything looks for it. So
      #   the change itself stops the walk. Seen are Ruby's own `refine`, `include`, `prepend`, `extend`, `public`, `private` and
      #   `protected`, and what Ruby calls `method_added` or one like it for: on these types, on what they have methods from, and
      #   on a refinement of those. Code that hides a change on purpose is a limit, since rules and decide are pure (RFC 0007):
      #   it can put another empty hook of Ruby's, such as `inherited`, in the place of `method_added`, or give one
      #   refinement a `method_added` of its own. Following the first takes the `callee_id` of every call to C, which made
      #   `Array#first` and `Module#===` 9 to 14% slower. A walk doesn't see code that calls `prepend_features` itself or replaces
      #   Module's `method_added` either, but that leaves something behind, which the look after the walks finds.
      # - Ruby shows nothing of what a hook does (TracePoint, set_trace_func), so there is no proof while the app has one on.
      class Watch
        # Pinky's own hooks, to tell them from the app's. A OneMethod is on for one method, and the others for every call.
        class Hook < TracePoint
          # In every thread: the code can hand a value to one that was already running.
          def on = enable(target_thread: nil)
        end

        class OneMethod < Hook
          attr_accessor :watched

          def on = enable(target: watched)
        end

        KERNEL = [Kernel, Kernel.singleton_class].freeze
        STARTS = {
          new: [Thread.singleton_class],
          start: [Thread.singleton_class],
          fork: [Thread.singleton_class, Process.singleton_class, Kernel, Kernel.singleton_class],
          _fork: [Process.singleton_class],
          # It goes on in another process, and Ruby doesn't call `_fork` for it (#319).
          daemon: [Process.singleton_class]
        }.freeze
        # What starts another program, and waits for it or not. Ruby 3 also starts one for a name that begins with "|", given
        # to `open` or to IO's `read` and the like, which Pipe looks for.
        PROGRAMS = { system: KERNEL, spawn: [*KERNEL, Process.singleton_class], "`": KERNEL, popen: [IO.singleton_class] }.freeze
        IN_PTY = %i[spawn getpty].freeze
        # What the walking thread uses to hand something to another one, or to wait for it: any method when there is no list.
        HANDS_OVER = {
          Queue => nil, SizedQueue => nil, ConditionVariable => nil, Ractor => nil, Ractor.singleton_class => nil,
          Thread => %i[run wakeup join value raise kill],
          # Ruby 4.0 has it, and Ruby's own signatures don't.
          **(Ractor.const_defined?(:Port) ? { Ractor.const_get(:Port) => nil } : {})
        }.freeze
        # What turns a hook on.
        HOOKS = {
          TracePoint => %i[enable], TracePoint.singleton_class => %i[trace], Thread => %i[set_trace_func add_trace_func],
          Kernel => %i[set_trace_func], Kernel.singleton_class => %i[set_trace_func]
        }.freeze
        HOOK_NAMES = HOOKS.values.compact.flatten.uniq.freeze
        # Those that Ruby writes in Ruby, and doesn't show as a call to C.
        IN_RUBY = [HANDS_OVER, HOOKS].flat_map do |owners|
          owners.flat_map do |owner, names|
            (names || owner.instance_methods(false)).select { |name| owner.method_defined?(name) || owner.private_method_defined?(name) }
                                                    .map { |name| owner.instance_method(name) }
                                                    .select { |method| RubyVM::InstructionSequence.of(method) }
          end
        end.freeze
        WAITS = %i[pass sleep].freeze
        # Where Ruby has `eql?` and `equal?` for Integer, String and Id.
        SILENT_IN = [String, Integer, Numeric, Kernel, BasicObject].freeze
        # Ruby calls the first six once a method was added, removed or undefined, in whatever way.
        ADDED = %i[method_added method_removed method_undefined
                   singleton_method_added singleton_method_removed singleton_method_undefined].freeze
        # Ruby has one C function for all six. RubysOwn::IDENTITY says why a hash tells it.
        ADDED_HASH = BasicObject.instance_method(:singleton_method_added).hash
        REFINE_HASH = Module.instance_method(:refine).hash
        CHANGES = [*ADDED, :include, :prepend, :extend, :public, :private, :protected].freeze
        PATIENCE = 1_000
        LONGEST_WAIT = 5
        # In seconds, for one walk (#175). The longest in the four apps took 0.17 s. Its stop can land in the code's own cleanup,
        # so it is well past LONGEST_WAIT, which code that works that long before it waits has.
        WALK_SECONDS = 10
        COUNTING = Mutex.new
        PINKY = "#{File.expand_path("../..", __dir__)}/".freeze
        # These end the check itself, and nothing can catch them.
        ENDS = %i[exit! exec].freeze
        BINDS = %i[bind bind_call super_method].freeze
        RAISES = %i[raise fail].freeze
        EXCEPTION = [Exception, Exception.singleton_class].freeze
        HOOKED = "it turns on a TracePoint or set_trace_func, and what that does can't be seen"
        OFF = "turn it off during the check, or don't load what turns it on, such as a debugger or a memory profiler"
        PURE = "take it out: decide, evolve, guards and rules are pure"
        LOAD_IT = "make that change where the app loads its code"
        private_constant :PROGRAMS, :IN_PTY, :SILENT_IN, :ADDED, :ADDED_HASH, :REFINE_HASH, :CHANGES, :LOAD_IT, :HOOKS, :HOOK_NAMES, :HANDS_OVER, :IN_RUBY, :WAITS, :PATIENCE, :LONGEST_WAIT, :COUNTING, :PINKY, :ENDS, :BINDS, :HOOKED, :OFF, :PURE, :STARTS, :RAISES, :KERNEL, :EXCEPTION

        # A NoTranslation when a Hash with `compare_by_identity` was turned into a proc, or nil. Ruby calls such a proc without
        # saying so, and it may have been made before the walk, so every proc is looked at.
        def self.hidden_lookup
          kept = kept_comparison
          return kept if kept
          return unless lookup_as_proc?

          NoTranslation.new(reason: "a Hash with compare_by_identity was turned into a proc, and calls to it can't be seen",
                            next_step: "use a Hash without compare_by_identity", location: "an unknown place")
        end

        # The same for a Method that compares with the value itself, taken from Ruby before the prover replaced it.
        def self.kept_comparison
          kept = ObjectSpace.each_object(Method).find do |method|
            next if !%i[eql? equal? ===].include?(method.original_name) || method.owner.name.to_s.start_with?("Pinky::")

            kept = method.receiver
            value?(kept) || (Module === kept && RubysOwn.mistakes?(kept))
          end
          return unless kept

          NoTranslation.new(reason: "Ruby's own #{kept.name} was kept as a Method, and answers \"no\" for an unknown value",
                            next_step: "call the method by its name", location: "an unknown place")
        end

        # The app's own methods that Ruby calls after a change, when they are written in Ruby: it doesn't show those as calls to C.
        def self.own_hooks = after_a_change.compact.select { |method| RubyVM::InstructionSequence.of(method) }

        # What Ruby calls after a change to anything that a value has its methods from, or to a refinement of it, with nil for
        # one that the app took out.
        def self.after_a_change
          places = [Integer, String, Id].flat_map { |type| type.ancestors + type.singleton_class.ancestors }.uniq.reject(&:singleton_class?)
          [*places.map(&:singleton_class), Refinement].product(ADDED).map do |place, name|
            place.instance_method(name) if place.method_defined?(name) || place.private_method_defined?(name)
          end.uniq { |method| method && [method.owner, method.name] }
        end

        # A NoTranslation when the app replaced one of those by something that is neither Ruby's own nor written in Ruby, such as
        # `&:itself`, or nil. Ruby calls that without saying that it does so for a change.
        def self.hidden_change
          return if after_a_change.all? { |method| method && (method.hash == ADDED_HASH || RubyVM::InstructionSequence.of(method)) }

          NoTranslation.new(reason: "Integer, String or an id has a method_added, or one like it, that hides a change to its methods",
                            next_step: "write that method with def", location: "an unknown place")
        end

        # A value that something may stand for.
        def self.value?(object) = Integer === object || String === object || Id === object

        def self.lookup_as_proc?
          ObjectSpace.each_object(Proc).any? do |code|
            code.lambda? && code.source_location.nil? && kept_by(code).any? { |kept| Hash === kept && kept.compare_by_identity? }
          end
        end

        # What Ruby's own part of the proc refers to.
        def self.kept_by(code)
          inside = ObjectSpace.reachable_objects_from(code) || []
          # escape: only Ruby's internal objects tell that a proc looks things up by identity, which would give a false
          # proof. Its signatures leave this constant out.
          inside.grep(ObjectSpace::InternalObjectWrapper).flat_map { |part| ObjectSpace.reachable_objects_from(part) || [] } # steep:ignore UnknownConstant
        end
        private_class_method :kept_comparison, :lookup_as_proc?, :kept_by

        def initialize
          @calls_since = 0
          @stopped = false
          @walk = nil
          @deadline = 0.0
          @hooked = false
          @thread = Thread.current
          @raising_at = nil
          @late_at = 0.0
        end

        # Watches for as long as the block runs. Once for all the walks, because it is slow to start.
        def open(&walks)
          hooks = listening
          TimeLimit.held { with(hooks) { TimeLimit.hearing(hooks) { |limit| timed(limit, &walks) } } }
        end

        # Whether this thread is in one of the hooks of `listening`, from the first moment to the last. An error from another
        # thread that lands there ends Ruby (#220). It looks for the hook's own block and not for the methods that it calls:
        # the thread is in the hook before and after those too, and most stops that end Ruby land there. `listening` itself
        # has returned before any walk, so a frame with its name is one of its blocks.
        def self.hearing?(thread)
          thread.backtrace_locations.to_a.any? { |frame| frame.base_label == "listening" && frame.path == __FILE__ }
        end

        # A NoTranslation when a hook that isn't Pinky's is on, or nil. Asked while this one watches, so that none can be turned
        # on unseen after it.
        def hooked
          return unless @hooked || Watch.others_hook?

          NoTranslation.new(reason: "a TracePoint, set_trace_func or Ractor is on, and what it does can't be seen",
                            next_step: OFF, location: "an unknown place", unsteady: true)
        end

        # Ruby lists the TracePoints, and only counts the rest.
        def self.others_hook?
          loop do
            hooks = hooks_on
            return true unless hooks.all?(Hook)

            on = without_coverage { TracePoint.stat.values.sum(&:first) }
            # When they differ, another check started or ended meanwhile, so the count says nothing.
            return on > hooks.count { |hook| !hook.is_a?(OneMethod) } if hooks == hooks_on
          end
        end

        def self.hooks_on = ObjectSpace.each_object(TracePoint).select(&:enabled?)

        # Coverage, which SimpleCov uses, is counted too, and runs none of the app's code. One check at a time, so that none
        # turns it back on while another counts.
        def self.without_coverage
          COUNTING.synchronize do
            next yield unless defined?(::Coverage.running?) && ::Coverage.running?

            begin
              ::Coverage.suspend
              yield
            ensure
              ::Coverage.resume
            end
          end
        end
        private_class_method :hooks_on, :without_coverage

        # Runs the code of one walk.
        # Its deadlines are set before the walk is: its clock, in another thread, would otherwise read those of the walk before.
        def over(walk)
          @deadline = now + LONGEST_WAIT
          @late_at = now + WALK_SECONDS
          @walk = walk
          @calls_since = 0
          @stopped = false
          @raising_at = nil
          walk.stop(HOOKED, next_step: OFF, unsteady: true) if @hooked # By another thread: here, it stops before it is on.
          yield
        ensure
          @walk = nil
          # A stop of this walk that its clock has started arrives here, inside the walk: none starts after this.
          TimeLimit.held_while_stopping
        end

        private

        # A walk that runs for longer than WALK_SECONDS is stopped by a clock in another thread (#175). Nothing that the walk's
        # code does can end it, such as `loop { }`, which calls nothing. A walk that goes on for GRACE after that ends the check.
        def timed(limit)
          clock = Thread.new { stop_late(limit) }
          begin
            yield
          ensure
            clock.kill.join
          end
        end

        def stop_late(limit)
          loop do
            walk = @walk
            next Clock.sleep(WALK_SECONDS) unless walk

            left = @late_at - now
            next Clock.sleep(left) if left.positive?
            next unless limit.stop_walk { walk.out_of_time(WALK_SECONDS) if @walk.equal?(walk) }

            Clock.sleep(TimeLimit::GRACE)
            limit.held_off if @walk.equal?(walk)
          end
        end

        # Every hook of a walk, in the order in which they go on. `hearing?` finds their blocks by the name of this method.
        def listening
          errors = Hook.new(:raise) { |event| raised(event.raised_exception) }
          # A TracePoint watches one method, so there is one for each.
          in_ruby = (IN_RUBY + Watch.own_hooks + Pipe::SEEN).map do |method|
            # A hook that is an alias of another method says its own name only as the one it was called by.
            hook = OneMethod.new(:call) { |event| called(event, ADDED.include?(event.callee_id) ? event.callee_id : event.method_id) }
            hook.tap { hook.watched = method }
          end
          calls = Hook.new(:c_call) { |event| called(event) }
          [errors, *in_ruby, calls]
        end

        def with(hooks)
          hooks.each(&:on)
          yield
        ensure
          hooks.each(&:disable)
        end

        def called(event, name = event.method_id)
          walk = @walk or return (@hooked ||= hook?(name, event.defined_class, event.self))

          owner = event.defined_class
          return unless matters?(walk, name, owner, event.self, event.callee_id)
          return called_elsewhere(walk, event, name) unless Thread.current.equal?(@thread)

          too_long(walk) if WAITS.include?(name)
          tell(walk, name) if walk.ended_elsewhere? && !Fiber.equal?(event.self) # Pinky's own `ensure` puts back what it changed there.
          reason, next_step = answers_without_asking(name, owner, event.self, event.callee_id) unless own_program?(name, owner, event)
          reason, next_step = "it hands something to another thread, or waits for one", PURE if hands_over?(name, owner)
          walk.stop(reason, next_step:) if reason && next_step

          if RAISES.include?(name) && KERNEL.include?(owner)
            @raising_at = depth
          elsif !EXCEPTION.include?(owner) # `raise` makes its exception before raising it
            @raising_at = nil
          end
        end

        # Whether `called` and `called_elsewhere` can do anything at all for this call. Most calls can't, and every one of
        # them is seen, so they are told apart first (#93). Anything that either of those acts on must be let through here:
        # a name that they ask about, a class in HANDS_OVER, a receiver that may look things up by identity, and every call
        # after a `raise` or after another thread ended the walk.
        #
        # An app that changes Ruby's own classes must not get a call past this. So it asks what those two ask, in the same
        # way. The names are the exception, for speed: Ruby finds a symbol in a `case` without calling anything, unless
        # the app has its own Symbol#===. That one would be asked `name === name` for a name in the list, so when it says no
        # to that, the call is let through.
        def matters?(walk, name, owner, object, called = name)
          case name
          when :enable, :trace, :set_trace_func, :add_trace_func, # HOOK_NAMES
               :new, :start, :fork, :_fork, :daemon, # STARTS
               :system, :spawn, :`, :popen, :getpty, :pinky_pipe, # PROGRAMS, IN_PTY, Pipe
               :exit!, :exec, :bind, :bind_call, :super_method, :raise, :fail, :pass, :sleep, # ENDS, BINDS, RAISES, WAITS
               :throw, :compatible?, :size, :refine, :each_object,
               :method_added, :method_removed, :method_undefined, # CHANGES
               :singleton_method_added, :singleton_method_removed, :singleton_method_undefined,
               :include, :prepend, :extend, :public, :private, :protected
            return true
          when :eql?, :equal?, :== # silent?
            return true if Watch.value?(object)
          when :===
            return true if called != name
          end
          return true if !(name === name) || HANDS_OVER.key?(owner) || @raising_at || walk.ended_elsewhere?

          case object
          when Hash, Set, ObjectSpace::WeakMap, ObjectSpace::WeakKeyMap then true
          else false
          end
        end

        # Stops the code when another thread has ended the walk, since the code may be waiting for an answer that never
        # comes. At once where it waits. Anywhere else the next call may be the code's own cleanup, such as the unlock of a
        # Mutex, so only once it has made many more. The same once the code was stopped, since its cleanup may wait too.
        def tell(walk, name)
          failure = walk.failure or return

          @calls_since += 1
          raise Walk::Stopped, failure if (WAITS.include?(name) && !@stopped) || (@calls_since % PATIENCE).zero?
        end

        # Stops code that still waits after a long time. The thread that it waits for may have ended, in this walk or in an
        # earlier one.
        def too_long(walk)
          return if now < @deadline

          walk.stop("it waited for more than #{LONGEST_WAIT} seconds, maybe for a thread that ended", next_step: PURE, unsteady: true)
        end

        def now = Clock.now

        # Ruby doesn't say what another thread was given, so one that has nothing to do with the walk counts too: a proof may be
        # missed, and never wrong. The walk only takes note, since stopping would end that thread, and leave the code waiting
        # for it. A thread that starts another one is no matter, since every thread is watched.
        def called_elsewhere(walk, event, name)
          owner = event.defined_class
          reason, next_step = answers_without_asking(name, owner, event.self, event.callee_id)
          return if reason.nil? || next_step.nil?

          @hooked = true if reason == HOOKED # It stays on for the walks after this one.
          return if STARTS[name]&.include?(owner) && owner == Thread.singleton_class
          # Another proof, which looks in its own thread for methods that the app changed (RubysOwn), and for objects that the
          # app kept. Nothing else of Pinky's is let through: its `dig` makes lookups for the app.
          return if %i[super_method each_object].include?(name) && event.path.start_with?(PINKY)
          return if own_program?(name, owner, event)

          walk.note("while the code runs, another thread does what it can't be trusted with: #{reason}",
                    next_step: "don't run that thread during the check, or #{next_step}")
        end

        def hands_over?(name, owner)
          return false unless HANDS_OVER.key?(owner)

          names = HANDS_OVER[owner]
          names.nil? || names.include?(name)
        end

        def hook?(name, owner, object) = HOOK_NAMES.include?(name) && HOOKS[owner]&.include?(name) && !(Hook === object) ? true : false

        # Why this call would give an answer that the walk can't trust, and what to do instead, or nil.
        def answers_without_asking(name, owner, object, called)
          if hook?(name, owner, object) then [HOOKED, PURE]
          elsif STARTS[name]&.include?(owner) then ["it starts a thread or a process", PURE]
          elsif program?(name, owner) then ["it starts another program, whose answer comes from outside the app", PURE]
          elsif ENDS.include?(name) && [*KERNEL, Process.singleton_class].include?(owner) then ["it ends the program", PURE]
          elsif name == :throw && KERNEL.include?(owner)
            ["it uses throw, which looks for the object itself", "use return or break"]
          elsif BINDS.include?(name) && [Method, UnboundMethod].include?(owner)
            ["it takes a method from a class to call it on something else", "call the method by its name"]
          elsif name == :compatible? && owner == Encoding.singleton_class
            ["it asks for the encoding of a text", "compare the encodings outside the rules"]
          elsif name == :size && unsized?(object)
            ["it asks for the size of a range of unknown values, or of an enumerator", "compute it from the first and the last value"]
          elsif changes?(name, owner, object, called)
            ["it changes what Integer, String or an id does while it runs (#{name})", LOAD_IT]
          elsif silent?(name, owner, object, called)
            ["it calls Ruby's own #{name} #{called == name ? "through a copy" : "under another name, #{called}"}, which answers \"no\" for an unknown value",
             "compare with ==, or with a class before ==="]
          elsif weak?(name, owner, object)
            ["it looks for an object that Ruby may have taken away", PURE]
          elsif by_identity?(object)
            ["it looks something up by identity", "use a Hash without compare_by_identity"]
          end
        end

        # Pinky starts Z3 while it walks, and the call that Pipe makes is Pinky's own too.
        def own_program?(name, owner, event) = name != :pinky_pipe && program?(name, owner) && event.path.start_with?(PINKY)

        def program?(name, owner)
          return true if PROGRAMS[name]&.include?(owner) || (name == :pinky_pipe && owner == Pipe.singleton_class)

          # escape: PTY is only there once the app requires it, and its signatures with it.
          IN_PTY.include?(name) && Object.const_defined?(:PTY) && owner == ::PTY.singleton_class # steep:ignore UnknownConstant
        end

        # Whether this changes the methods of what a value may be. A refinement says nothing of what it refines when it is made.
        def changes?(name, owner, object, called)
          return false unless Module === object
          return RubysOwn.copy?(owner, called, REFINE_HASH) if name == :refine
          return false unless CHANGES.include?(name)

          object = object.target if ::Refinement === object
          return false unless object # What it refined is gone.

          [Integer, String, Id].any? { |type| type <= object || type.singleton_class <= object }
        end

        # Whether this is an alias or a copy of a method that answers "no" for what stands for a value. Ruby doesn't show what
        # the method is given, so one that only ever sees known values stops the walk too.
        def silent?(name, owner, object, called)
          return false if StandIn === object

          case name
          when :eql?, :equal? then (called != name || !SILENT_IN.include?(owner)) && Watch.value?(object)
          when :=== then called != name && Module === object && RubysOwn.mistakes?(object)
          # RubysOwn has asked about the ones that Integer and String have under its own name.
          when :== then (called != name || ![Integer, String].include?(owner)) && Watch.value?(object) && RubysOwn.copy?(owner, called, RubysOwn::IDENTITY)
          else false
          end
        end

        # What finds an object that nothing refers to any more, until Ruby collects it.
        def weak?(name, owner, object) = ObjectSpace::WeakKeyMap === object || (name == :each_object && [ObjectSpace, ObjectSpace.singleton_class].include?(owner))

        # Ruby answers nil for a range that starts with an unknown value. An enumerator doesn't say what it goes through.
        def unsized?(object)
          case object
          when Range then [object.begin, object.end].any? { |limit| StandIn === limit }
          when Enumerator then true
          else false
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

          # A thread can use a value of an earlier walk, and answer the code of this one. A Stopped in another thread is of
          # another proof.
          case error
          when Walk::Stopped
            return unless here

            @deadline = now + LONGEST_WAIT unless @stopped # The cleanup has its own time.
            @stopped = true
            walk.note_stopped(error)
          when Walk::StoppedElsewhere then walk.note_stopped(error)
          end
          return if by_the_code || !error.instance_of?(TypeError)

          return walk.note("Ruby raises a TypeError, maybe only for an unknown value (#{error.message})") if here

          walk.note("while the code runs, another thread raises a TypeError, maybe only for an unknown value (#{error.message})",
                    next_step: "don't run that thread during the check")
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

      # Ruby 3 starts a program for a name that begins with "|", given to `open`, or to IO's own `read` and the like, and not
      # File's. Ruby doesn't show what a method of its own is given, so these look, and call `pinky_pipe` for Watch to see.
      module Pipe
        def self.pinky_pipe = nil

        ON = RUBY_VERSION < "4"
        SEEN = [singleton_class.instance_method(:pinky_pipe)].select { ON }.freeze

        def self.command?(name) = ::String.try_convert(name.respond_to?(:to_path) ? name.to_path : name)&.start_with?("|") || false

        # Kernel's `open` asks `to_open` first.
        module Opens
          def open(name, ...) = (Pipe.pinky_pipe if !name.respond_to?(:to_open) && Pipe.command?(name)) || super
        end

        module OpensInside
          include Opens

          private :open
        end

        module Reads
          %i[read readlines foreach write binread binwrite].each do |reads|
            module_eval("def #{reads}(name, ...) = (Pipe.pinky_pipe if equal?(::IO) && Pipe.command?(name)) || super", __FILE__, __LINE__)
          end
        end

        if ON
          Kernel.singleton_class.prepend(Opens)
          Kernel.prepend(OpensInside)
          IO.singleton_class.prepend(Reads)
        end
      end
    end
  end
end
