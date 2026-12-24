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
      mod.constants(false).each { |name| mod.send(:const_added, name) }
    end

    def self.included(mod)
      Internal.misdeclared "#{mod} includes Pinky::Module", "write extend Pinky::Module."
    end

    # Names the operations that anyone may call: `exposes :board` makes `Crossings.board(…)` run `Board`. Without any,
    # returns those declared.
    def exposes(*names)
      return (@exposes || []).freeze if names.empty?

      @exposes = shown = show("exposes", names, @exposes)
      names.each do |name|
        define_singleton_method(name) do |*unnamed, **values|
          # escape: Ruby's own signature forgets that self is still this module, and what the block is given.
          # @type self: ::Module & Module
          # @type var values: Internal::given
          Internal.call(operation(name), values, unnamed:)
        end
      end
      shown
    end

    # Names the operations that other modules' flows may use, and that nobody can call alone. Without any, returns
    # those declared.
    def offers(*names)
      return (@offers || []).freeze if names.empty?

      @offers = show("offers", names, @offers)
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

    # The names of the constants defined here. Ruby doesn't list the private ones.
    def inside = @inside ||= []

    # Ruby calls this for each constant defined here, also for one that is loaded later.
    def const_added(constant)
      super
      inside << constant
      name = Internal::Names.snake(constant)
      return private_constant(constant) unless [*exposes, *offers].include?(name)

      operation(name) unless autoload?(constant, false)
    end

    # The operation that a call's name stands for.
    def operation(name)
      constant = inside.find { |c| Internal::Names.snake(c) == name }
      found = const_get(constant, false) if constant
      return found if found.is_a?(::Class) && found < Operation

      wanted = name.name.split("_").map(&:capitalize).join
      Internal.misdeclared "#{self} shows #{name}, but #{constant ? "#{constant} is not an operation" : "has no #{wanted}"}",
                           "define class #{wanted} < Pinky::Operation in it, or correct the name."
    end

    def method_missing(name, ...)
      # escape: every object has a method_missing, but Ruby's own signatures leave it out.
      return super unless offers.include?(name) # steep:ignore UnexpectedSuper

      raise NoMethodError.new("#{self} offers #{name} to flows only, so nobody can call it alone.\n" \
                              "Next: call a flow that uses it, or add it to exposes instead.", name, receiver: self)
    end
  end
end
