# frozen_string_literal: true

module Pinky
  # A bounded context: one model, one vocabulary, and the only boundary between parts of an app (RFC 0004). A Ruby
  # module becomes one with `extend Pinky::Module`.
  #
  # Every constant defined in it is private, so code outside can't name its aggregates, its events or anything else.
  # The operations it exposes or offers stay public, because another module's flow names them.
  module Module
    def self.extended(mod)
      if !mod.is_a?(::Module) || mod.is_a?(::Class)
        Internal.misdeclared "#{mod} is not a Ruby module", "write module Name, and extend Pinky::Module inside it."
      end
      # Saying it again of a module that load_app has checked changes nothing.
      return if mod.instance_variable_defined?(:@loaded_from)

      # The file that says extend: none for code evaluated from a string, which has only the path it was given.
      line = caller_locations(1, 1)&.first
      Internal::Layout.made(mod, (line&.absolute_path || line&.path).to_s)
      mod.constants(false).each { |name| mod.send(:const_added, name) }
    end

    def self.included(mod)
      Internal.misdeclared "#{mod} includes Pinky::Module", "write extend Pinky::Module."
    end

    # Names the operations, flows and listings that anyone may call: `exposes :board` makes `Crossings.board(…)` run
    # `Board`. Without any, returns those declared.
    def exposes(*names)
      return (@exposes || []).freeze if names.empty?

      @exposes = shown = show("exposes", names, @exposes)
      names.each do |name|
        define_singleton_method(name) do |*unnamed, **values|
          # escape: Ruby's own signature forgets that self is still this module, and what the block is given.
          # @type self: ::Module & Module
          # @type var values: Internal::given
          called = operation(name)
          next Internal.list(called, values, unnamed:) if called < Listing

          # escape: Steep doesn't narrow the union by the comparisons here.
          runs = _ = called
          called < Flow ? Internal.run_flow(runs, values, unnamed:) : Internal.call(runs, values, unnamed:)
        end
      end
      shown
    end

    # Names the operations that other modules' flows may use, and that nobody can call alone. Without any, returns
    # those declared. A listing is never offered, since nothing is decided from it (RFC 0006).
    def offers(*names)
      return (@offers || []).freeze if names.empty?

      @offers = shown = show("offers", names, @offers)
      inside.each do |constant|
        next if !shown.include?(Internal::Names.snake(constant)) || autoload?(constant, false)

        found = const_get(constant, false)
        offered_listing(found) if found.is_a?(::Class) && found < Listing
        offered_flow(found) if found.is_a?(::Class) && found < Flow
      end
      shown
    end

    private

    def show(line, names, declared)
      Internal.misdeclared "#{self} has two #{line} lines", "name every operation in one." if declared

      names.each { |name| check_shown(line, name) }
      Internal.misdeclared "#{self} #{line} an operation twice", "name each one once." if names.uniq!

      inside.each { |constant| public_constant(constant) if names.include?(Internal::Names.snake(constant)) }
      names.freeze
    end

    def check_shown(line, name)
      unless name.is_a?(Symbol) && name.match?(/\A[a-z][a-z\d_]*\z/)
        Internal.misdeclared "#{self} #{line} #{name.inspect}, which is not the name of a call",
                             "write the operation's class in small letters: :board_with_pass for BoardWithPass."
      end
      if [*exposes, *offers].include?(name)
        Internal.misdeclared "#{self} both exposes and offers #{name}",
                             "keep one: an offered operation is never called alone."
      end
      return unless ::Module.method_defined?(name) || Module.method_defined?(name)

      Internal.misdeclared "#{self} #{line} #{name}, which is already a method of every module",
                           "give the operation another name."
    end

    def loaded_from(folder) = @loaded_from = folder

    # The names of the constants defined here. Ruby doesn't list the private ones.
    def inside = @inside ||= []

    # Ruby calls this for each constant defined here, also for one that is loaded later.
    def const_added(constant)
      super
      inside << constant
      # Set once load_app has checked the app.
      folder = @loaded_from
      Internal::Layout.refuse_later(self, constant, folder) if folder
      name = Internal::Names.snake(constant)
      return private_constant(constant) unless [*exposes, *offers].include?(name)

      operation(name) unless autoload?(constant, false)
    end

    # The operation, the flow or the listing that a call's name stands for.
    def operation(name)
      constant = inside.find { |c| Internal::Names.snake(c) == name }
      found = const_get(constant, false) if constant
      return offered_listing(found) if found.is_a?(::Class) && found < Listing && offers.include?(name)
      return offered_flow(found) if found.is_a?(::Class) && found < Flow && offers.include?(name)
      return found if found.is_a?(::Class) && (found < Operation || found < Flow || found < Listing)

      wanted = name.name.split("_").map(&:capitalize).join
      Internal.misdeclared "#{self} shows #{name}, but #{constant ? "#{constant} is not an operation, a flow or a listing" : "has no #{wanted}"}",
                           "define class #{wanted} < Pinky::Operation, Pinky::Flow or Pinky::Listing in it, or correct the name."
    end

    # Nothing is decided from a listing, so no flow may use one (RFC 0006, "Listing many aggregates").
    def offered_listing(listing)
      Internal.misdeclared "#{self} offers #{listing}, which is a listing",
                           "write it in exposes: a listing is never a part of a flow, since nothing is decided from it."
    end

    # A part of a flow is one operation, so a flow is never one (RFC 0008, "part").
    def offered_flow(flow)
      Internal.misdeclared "#{self} offers #{flow}, which is a flow",
                           "write it in exposes, or offer the operations it runs: a part of a flow is one operation."
    end

    def method_missing(name, ...)
      # escape: every object has a method_missing, but Ruby's own signatures leave it out.
      return super unless offers.include?(name) # steep:ignore UnexpectedSuper

      raise NoMethodError.new("#{self} offers #{name} to flows only, so nobody can call it alone.\n" \
                              "Next: call a flow that uses it, or add it to exposes instead.", name, receiver: self)
    end
  end
end
