# frozen_string_literal: true

module Pinky
  # The id of an aggregate. Its form is internal: it can be stored, passed and compared, and nothing more
  # (RFC 0008, "What is public"). Pinky makes ids; an app never builds one. An id is unique within its kind, the
  # aggregate's class (RFC 0006), so it carries that kind, and two kinds never share an id. It also carries a token of the
  # store that made it, so that it never finds an aggregate of another store.
  #
  # A field of type `Pinky::Id` takes an id of any kind, and stays that way: narrowing it would break apps. An id of one
  # kind only would be a new type, with an RFC of its own.
  class Id
    private_class_method :new

    def initialize(kind, key, store)
      @kind = kind
      @key = key
      @store = store
      freeze
    end

    def ==(other) = other.is_a?(Id) && kind == other.kind && key == other.key && store == other.store
    alias eql? ==

    # It makes no object, since a search asks for it all the time. The kind counts: ids of two kinds often have the same key,
    # and a Hash is slow when many of its keys have the same hash. It isn't kept: an id that goes through Marshal to another
    # process would bring a hash that is wrong there.
    def hash = @kind.hash ^ @key.hash

    def inspect = "#<Pinky::Id #{@kind} #{@key}>"
    alias to_s inspect

    # The aggregate's class. Internal, like the rest of its form.
    attr_reader :kind

    # Whether the store with this token made the id.
    def made_by?(token) = store == token

    protected

    attr_reader :key, :store
  end
end
