# frozen_string_literal: true

module Pinky
  # The id of an aggregate. Its form is internal: it can be stored, passed and compared, and nothing more
  # (RFC 0008, "What is public"). Pinky makes ids; an app never builds one.
  class Id
    private_class_method :new

    def initialize(key)
      @key = key
      freeze
    end

    def ==(other) = other.is_a?(Id) && key == other.key
    alias eql? ==

    def hash = [Id, @key].hash

    def inspect = "#<Pinky::Id #{@key}>"
    alias to_s inspect

    protected

    attr_reader :key
  end
end
