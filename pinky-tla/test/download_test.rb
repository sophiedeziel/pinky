# frozen_string_literal: true

require "minitest/autorun"
require_relative "support/programs"

# Fetching a file and checking what came. A pretend network answers, since the tests use none.
class DownloadTest < Minitest::Test
  include Programs

  # Answers in the place of Net::HTTP: a list of parts for a file, another address, or an error to raise.
  Network = Struct.new(:answers) do
    def start(host, _port, use_ssl:, **) = use_ssl ? yield(Connection.new(host, answers)) : raise("not HTTPS")
  end
  Connection = Struct.new(:host, :answers) do
    def request_get(path, _headers)
      found = answers.fetch("#{host}#{path}")
      raise found if found.is_a?(Exception)

      type = { Array => Net::HTTPOK, String => Net::HTTPFound, Integer => Net::HTTPNotFound }.fetch(found.class)
      type.new("1.1", type::CODE_TO_OBJ&.key(type) || "404", "").tap do |response|
        response["location"] = found if found.is_a?(String)
        response.define_singleton_method(:read_body) { |&part| found.each(&part) } if found.is_a?(Array)
        yield response
      end
    end
  end

  FILE = %w[one two three].freeze
  SHA256 = Digest::SHA256.hexdigest(FILE.join)

  def fetch(answers, sha256: SHA256, size: FILE.join.bytesize)
    TLA::Download.new(url: "https://a.test/java", size:, sha256:).to(path("java"), http: Network.new(answers))
  end

  def test_the_expected_file_is_kept
    fetch({ "a.test/java" => FILE })

    assert_equal FILE.join, File.binread(path("java"))
  end

  def test_another_address_is_followed
    fetch({ "a.test/java" => "https://b.test/x?y=1", "b.test/x?y=1" => FILE })

    assert_equal FILE.join, File.binread(path("java"))
  end

  def test_an_address_without_https_or_without_end_is_refused
    assert_no_answer(%r{http://b\.test/java, which isn't HTTPS}) { fetch({ "a.test/java" => "http://b.test/java" }) }
    File.delete(path("java"))
    assert_no_answer(/without end/) { fetch({ "a.test/java" => "https://a.test/java" }) }
  end

  def test_a_file_with_another_fingerprint_is_refused
    message = assert_no_answer(/isn't the file that Pinky expects/) { fetch({ "a.test/java" => %w[one two thref] }) }

    assert_includes message, SHA256
  end

  def test_a_file_that_was_cut_short_is_refused
    assert_no_answer(/only 6 of its 11 bytes came/) { fetch({ "a.test/java" => %w[one two] }) }
  end

  def test_a_file_that_is_too_large_is_refused_before_it_is_written
    assert_no_answer(/larger than the 11 bytes/) { fetch({ "a.test/java" => [*FILE, "!" * 100] }) }
    assert_equal 11, File.size(path("java"))
  end

  def test_a_network_that_fails_is_no_answer
    assert_no_answer(/the server answered 404/) { fetch({ "a.test/java" => 404 }) }
    [SocketError.new("no such host"), Errno::ECONNRESET.new, Net::ReadTimeout.new, OpenSSL::SSL::SSLError.new("bad certificate")].each do |error|
      File.delete(path("java"))
      assert_no_answer(/couldn't be fetched: .*#{error.class}/) { fetch({ "a.test/java" => error }) }
    end
  end

  def test_a_file_that_is_there_is_never_written_over
    write("java", "mine")

    assert_no_answer(/File exists/) { fetch({ "a.test/java" => FILE }) }
    assert_equal "mine", File.read(path("java"))
  end
end
