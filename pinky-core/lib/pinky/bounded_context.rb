# frozen_string_literal: true

module Pinky
  # A bounded context: one model, one vocabulary, and the only boundary between parts of an app (RFC 0004). A Ruby
  # module becomes one with `extend Pinky::BoundedContext`.
  #
  # Every constant defined in it is private, so code outside can't name its aggregates, its events or anything else.
  # The operations it exposes, to everyone or to flows, stay public, because another module's flow names them.
  #
  # A call that the app exposes is a method of the module, and would replace one of Pinky's here. No call starts with `_`, so
  # each private method does, and Ruby's own are called on Kernel (#287).
  module BoundedContext
    include Internal::Keywords

    # The private methods of a module that Ruby calls itself, as the app's lines run. They can't have another name.
    RUBYS = %i[method_missing const_added method_added singleton_method_added].freeze
    private_constant :RUBYS

    def self.extended(mod)
      if !mod.is_a?(Module) || mod.is_a?(::Class)
        Internal.misdeclared "#{mod} is not a Ruby module", "write module Name, and extend Pinky::BoundedContext inside it."
      end
      # Saying it again of a module that load_app has checked changes nothing.
      return if mod.instance_variable_defined?(:@loaded_from)

      # The file that says extend: none for code evaluated from a string, which has only the path it was given.
      line = Kernel.caller_locations(1, 1)&.first
      Internal::Layout.made(mod, (line&.absolute_path || line&.path).to_s)
      # Sorted, since Ruby's own order isn't the same on every version (#238).
      mod.constants(false).sort.each { |name| mod.send(:const_added, name) }
    end

    def self.included(mod)
      Internal.misdeclared "#{mod} includes Pinky::BoundedContext", "write extend Pinky::BoundedContext."
    end

    # Names the operations, flows and listings that anyone may call: `exposes :board` makes `Crossings.board(…)` run
    # `Board`. With `to: :flows`, names the operations that a flow of any module may use as a part, and that nobody can
    # call alone. A listing is never one of those, since nothing is decided from it (RFC 0006). Without any names,
    # returns those declared.
    def exposes(*names, to: nil)
      unless to.nil? || to == :flows
        Internal.misdeclared "#{self} exposes to: #{to.inspect}, and to: takes only :flows",
                             "write to: :flows, or leave to: out for what anyone may call."
      end
      return ((to ? @to_flows : @exposes) || []).freeze if names.empty?

      to ? _expose_to_flows(names) : _expose_to_everyone(names)
    end

    # What a caller passes to one of the calls exposed to everyone, by name, in the order a call judges it (RFC 0020):
    # `Passes.inputs(:use_rides)` gives `{pass_id: {type: Pinky::Id, of: "Passes::Pass"}, rides: {type: Integer, min: 1}}`.
    def inputs(name)
      _refuse_inputs(name) unless exposes.include?(name)

      Internal.inputs(_operation(name)).to_h { |field| [field.name, field.to_caller] }.freeze
    end

    private

    # A call that exists and isn't exposed gets the same answer as one that doesn't exist, so nothing private is given away.
    def _refuse_inputs(name)
      if exposes(to: :flows).include?(name)
        Internal.misdeclared "#{self} exposes #{name} to flows only, so nobody can call it alone",
                             "ask for the inputs of a flow that uses it."
      end
      if exposes.empty?
        Internal.misdeclared "#{self} exposes no call to everyone",
                             "name the calls that anyone may make in its exposes line."
      end

      meant = Internal::Names.closest(name, exposes)
      written = name.is_a?(Symbol) ? name.name : name.inspect
      Kernel.raise ArgumentError, "#{self} exposes no call #{written}.#{" Did you mean #{meant}?" if meant}\n" \
                           "Next: write one of the calls it exposes: #{exposes.join(", ")}."
    end

    def _expose_to_everyone(names)
      @exposes = shown = _show("exposes", "exposes", names, @exposes)
      names.each do |name|
        define_singleton_method(name) do |*unnamed, **values, &block|
          # escape: Ruby's own signature forgets that self is still this module, and what the block is given.
          # @type self: Module & BoundedContext
          # @type var values: Internal::given
          # Ruby calls these itself, with a name first. A caller gives every value by name.
          # escape: Steep looks for the super of the method around this block, and not of the one it defines.
          next super(*unnamed, **values, &block) if RUBYS.include?(name) && unnamed.first.is_a?(Symbol) # steep:ignore UnexpectedSuper

          called = _operation(name)
          next Internal.list(called, values, unnamed:) if called < Listing

          # escape: Steep doesn't narrow the union by the comparisons here.
          runs = _ = called
          called < Flow ? Internal.run_flow(runs, values, unnamed:) : Internal.call(runs, values, unnamed:)
        end
      end
      shown
    end

    def _expose_to_flows(names)
      @to_flows = shown = _show("exposes to flows", "exposes …, to: :flows", names, @to_flows)
      _inside.each do |constant|
        next if !shown.include?(Internal::Names.snake(constant)) || autoload?(constant, false)

        found = const_get(constant, false)
        _refuse_listing_to_flows(found) if found.is_a?(::Class) && found < Listing
        _refuse_flow_to_flows(found) if found.is_a?(::Class) && found < Flow
      end
      shown
    end

    # What `exposes …, to: :flows` replaces (RFC 0015). No longer a keyword: it only says what to write, from the app's line.
    def offers(*names)
      line = Kernel.caller_locations(1, 1)&.first
      written = names.any? && names.all?(Symbol) ? names.map(&:inspect).join(", ") : ":x"
      Kernel.raise ArgumentError, "#{self} has no keyword offers, at #{line&.path}:#{line&.lineno}: it is now exposes …, to: :flows.\n" \
                           "Next: write exposes #{written}, to: :flows.", Kernel.caller(1), cause: nil
    end

    # Every name it exposes, to everyone or to flows.
    def _all_exposed = [*exposes, *exposes(to: :flows)]

    def _pinky_keywords = %i[exposes]

    def _pinky_body = "<module:"

    # `says` is what a sentence says the module does, and `line` is what it writes.
    def _show(says, line, names, declared)
      Internal.misdeclared "#{self} has two #{line} lines", "name every operation in one." if declared

      names.each { |name| _check_shown(says, name) }
      Internal.misdeclared "#{self} #{says} an operation twice", "name each one once." if names.uniq!

      _inside.each { |constant| public_constant(constant) if names.include?(Internal::Names.snake(constant)) }
      names.freeze
    end

    def _check_shown(says, name)
      unless name.is_a?(Symbol) && name.match?(/\A[a-z][a-z\d_]*\z/)
        Internal.misdeclared "#{self} #{says} #{name.inspect}, which is not the name of a call",
                             "write the operation's class in small letters: :board_with_pass for BoardWithPass."
      end
      if _all_exposed.include?(name)
        Internal.misdeclared "#{self} exposes #{name} both to everyone and to flows",
                             "keep one: an operation exposed to flows is never called alone."
      end
      return unless Module.method_defined?(name) || BoundedContext.method_defined?(name)

      Internal.misdeclared "#{self} #{says} #{name}, which is already a method of every module",
                           "give the operation another name."
    end

    def _loaded_from(folder) = @loaded_from = folder

    # The names of the constants defined here. Ruby doesn't list the private ones.
    def _inside = @inside ||= []

    # Ruby calls this for each constant defined here, also for one that is loaded later.
    def const_added(constant)
      super
      _inside << constant
      # Set once load_app has checked the app.
      folder = @loaded_from
      Internal::Layout.refuse_later(self, constant, folder) if folder
      name = Internal::Names.snake(constant)
      return private_constant(constant) unless _all_exposed.include?(name)

      _operation(name) unless autoload?(constant, false)
    end

    # The operation, the flow or the listing that a call's name stands for.
    def _operation(name)
      constant = _inside.find { |c| Internal::Names.snake(c) == name }
      found = const_get(constant, false) if constant
      return _refuse_listing_to_flows(found) if found.is_a?(::Class) && found < Listing && exposes(to: :flows).include?(name)
      return _refuse_flow_to_flows(found) if found.is_a?(::Class) && found < Flow && exposes(to: :flows).include?(name)
      return found if found.is_a?(::Class) && (found < Operation || found < Flow || found < Listing)

      wanted = name.name.split("_").map(&:capitalize).join
      Internal.misdeclared "#{self} shows #{name}, but #{constant ? "#{constant} is not an operation, a flow or a listing" : "has no #{wanted}"}",
                           "define class #{wanted} < Pinky::Operation, Pinky::Flow or Pinky::Listing in it, or correct the name."
    end

    # Nothing is decided from a listing, so no flow may use one (RFC 0006, "Listing many aggregates").
    def _refuse_listing_to_flows(listing)
      Internal.misdeclared "#{self} exposes #{listing} to flows, and it is a listing",
                           "write it in exposes without to:, since a listing is never a part of a flow: nothing is decided from it."
    end

    # A part of a flow is one operation, so a flow is never one (RFC 0008, "part").
    def _refuse_flow_to_flows(flow)
      Internal.misdeclared "#{self} exposes #{flow} to flows, and it is a flow",
                           "write it in exposes without to:, or expose to flows the operations it runs: a part of a flow is one operation."
    end

    def method_missing(name, ...)
      return super unless exposes(to: :flows).include?(name)

      Kernel.raise NoMethodError.new("#{self} exposes #{name} to flows only, so nobody can call it alone.\n" \
                              "Next: call a flow that uses it, or write it in exposes without to:.", name, receiver: self)
    end
  end
end

module Pinky
  # Its name before v0.1.0 (RFC 0037). Only Pinky::Module, written in full, reaches here: a bare Module is Ruby's.
  def self.const_missing(name)
    return super unless name == :Module

    error = NameError.new("Pinky::Module is now Pinky::BoundedContext.\nNext: write extend Pinky::BoundedContext.")
    # It points at the app's line that names it, not at this one.
    error.set_backtrace(Kernel.caller(1))
    Kernel.raise error, cause: nil
  end
end
