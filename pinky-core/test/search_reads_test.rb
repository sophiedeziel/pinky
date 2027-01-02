# frozen_string_literal: true

require "minitest/autorun"
require "pinky"

# chirp's posts (#74): a read's guard, which no rule can make justified, and a read part of a flow, whose refusal the
# flow's own rules keep.
class SearchReadsTest < Minitest::Test
  # Posts with ShowPost's guard, and ReplyToPost's rules as `rules`: each a code and whether it holds after the flow.
  # With `author`, the flow ends with CheckAuthor, which refuses an id that names no account, as chirp's refuses a post's id.
  # A flow is found through its module's name, so each one gets a constant.
  def self.posts(rules = [], shown: proc { |post| post.status == :live }, author: false)
    @posts = (@posts || 0) + 1
    const_set(:"Posts#{@posts}", Module.new do
      extend Pinky::BoundedContext
      exposes :write_post, :delete_post, :show_post, :reply_to_post, *(author ? [:sign_up] : [])
      exposes :write_reply, :check_parent, *(author ? [:check_author] : []), to: :flows

      written = const_set(:PostWritten, Class.new(Pinky::Event))
      deleted = const_set(:PostDeleted, Class.new(Pinky::Event))
      replied = const_set(:ReplyWritten, Class.new(Pinky::Event))

      post = const_set :Post, Class.new(Pinky::Aggregate) {
        field :likes, Integer

        machine :status, refusal: :deleted do
          on written, to: :live
          on deleted, from: :live, to: :deleted
        end

        evolve do
          creates(written) { |_| new(likes: 0) }
          on deleted
        end
      }
      reply = const_set :Reply, Class.new(Pinky::Aggregate) {
        field :likes, Integer
        evolve { creates(replied) { |_| new(likes: 0) } }
      }

      const_set :WritePost, Class.new(Pinky::Operation) {
        creates post
        emits written
        define_method(:decide) { |_input| [written.new] }
      }
      const_set :DeletePost, Class.new(Pinky::Operation) {
        changes post
        emits deleted
        define_method(:decide) { |_post, _input| [deleted.new] }
      }
      const_set :ShowPost, Class.new(Pinky::Operation) {
        reads post
        answers :likes
        requires("the post has not been deleted", refusal: :deleted, &shown)
      }
      write_reply = const_set :WriteReply, Class.new(Pinky::Operation) {
        creates reply
        emits replied
        define_method(:decide) { |_input| [replied.new] }
      }
      check_parent = const_set :CheckParent, Class.new(Pinky::Operation) {
        reads post
        answers :likes
        requires("the parent has not been deleted", refusal: :parent_deleted) { |parent| parent.status == :live }
      }
      if author
        signed_up = const_set(:SignedUp, Class.new(Pinky::Event))
        account = const_set :Account, Class.new(Pinky::Aggregate) {
          field :likes, Integer
          evolve { creates(signed_up) { |_| new(likes: 0) } }
        }
        const_set :SignUp, Class.new(Pinky::Operation) {
          creates account
          emits signed_up
          define_method(:decide) { |_input| [signed_up.new] }
        }
        check_author = const_set :CheckAuthor, Class.new(Pinky::Operation) {
          reads account
          answers :likes
        }
      end
      const_set :ReplyToPost, Class.new(Pinky::Flow) {
        part write_reply
        part check_parent, likes: :parent_likes
        part check_author, likes: :author_likes if check_author

        rules.each do |code|
          ensures("a new reply names a post that is not deleted (#{code})", refusal: code) { |_b, after, _i| after.post.status == :live }
        end
      }
    end)
  end

  def search(posts) = Pinky::Internal::Search.run(posts)

  # What each step of a finding calls, in words.
  def steps(finding) = finding.run.steps.map { |step| Pinky::Internal::Names.snake(step.operation.name.split("::").last) }

  # ShowPost refuses a deleted post, and the flow keeps CheckParent's refusal with its rule.
  def test_a_reads_refusal_is_never_judged
    result = search(SearchReadsTest.posts([:parent_deleted]))

    assert_empty result.findings
    assert result.exhausted
  end

  # A read's guards are still played: one that gives a number is found.
  def test_a_read_guard_that_gives_a_number_is_still_found
    finding, *others = search(SearchReadsTest.posts([:parent_deleted], shown: proc { 1 })).findings

    assert_empty others
    assert_equal :error, finding.kind
    assert_equal %i[write_post show_post], steps(finding)
    assert_match(/"the post has not been deleted" gave 1, which is neither true nor false/, finding.message)
  end

  # Without a rule of the flow that names :parent_deleted, CheckParent's refusal keeps nothing, so it is still found.
  def test_a_read_parts_refusal_no_flow_rule_names_is_found
    [[], [:gone]].each do |rules|
      finding, *others = search(SearchReadsTest.posts(rules)).findings

      assert_empty others, rules.inspect
      assert_equal :unjustified_refusal, finding.kind
      assert_equal %i[write_post delete_post reply_to_post], steps(finding)
      assert_match(/\Arefused with :parent_deleted \(in CheckParent: needs: the parent has not been deleted\)/, finding.message)
    end
  end

  # chirp's ReplyToPost: with CheckParent unguarded, CheckAuthor refuses an id that names no account, so the call is refused
  # either way, and CheckParent's refusal isn't judged, as an operation's isn't when it would be refused unguarded.
  def test_a_part_whose_flow_is_refused_anyway_unguarded_is_not_judged
    result = search(SearchReadsTest.posts([:parent_deleted], author: true))

    assert_empty result.findings
  end

  # Both rules break when CheckParent is unguarded, and the second one written names its code.
  def test_a_part_is_justified_by_any_flow_rule_it_would_break_in_either_order
    [%i[gone parent_deleted], %i[parent_deleted gone]].each do |rules|
      result = search(SearchReadsTest.posts(rules))

      assert_empty result.findings, rules.inspect
      assert result.exhausted
    end
  end
end
