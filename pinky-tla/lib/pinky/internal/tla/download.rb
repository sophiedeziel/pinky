# frozen_string_literal: true

require "digest"
require "net/http"
require "openssl"

module Pinky
  module Internal
    module TLA
      # A file to fetch over HTTPS, and what it has to be: its size in bytes, and its SHA-256 fingerprint.
      Download = Data.define(:url, :size, :sha256) do
        # @implements Download

        # Writes the file to `path`, which has to be new. Nothing may read it before this returns: it raises NoAnswer unless
        # every byte came, and the fingerprint is the expected one.
        def to(path, http: Net::HTTP)
          File.open(path, File::WRONLY | File::CREAT | File::EXCL | File::BINARY) { |file| fetch(URI(url), file, http, Download::REDIRECTS) }
          check(path)
        rescue SocketError, SystemCallError, IOError, Timeout::Error, OpenSSL::SSL::SSLError, Net::ProtocolError, Net::HTTPBadResponse, URI::Error => e
          failed("#{e.message} (#{e.class})")
        end

        private

        def fetch(uri, file, http, redirects)
          host = uri.host
          failed("it leads to #{uri}, which isn't HTTPS") unless uri.is_a?(URI::HTTPS) && host

          answer = http.start(host, uri.port, use_ssl: true, open_timeout: 30, read_timeout: 60) do |connection|
            connection.request_get(uri.request_uri, "Accept-Encoding" => "identity") { |response| keep(response, file) if Net::HTTPSuccess === response }
          end
          return if Net::HTTPSuccess === answer

          elsewhere = answer["location"] if Net::HTTPRedirection === answer
          failed("the server answered #{answer.code}") unless elsewhere
          failed("it leads from one address to another without end") if redirects.zero?
          fetch(uri.merge(elsewhere), file, http, redirects - 1)
        end

        # Stops as soon as there is too much, so that a wrong answer can't fill the disk.
        def keep(response, file)
          written = 0
          response.read_body do |part|
            written += part.bytesize
            failed("it is larger than the #{size} bytes expected") if written > size
            file.write(part)
          end
        end

        def check(path)
          got = File.size(path)
          failed("only #{got} of its #{size} bytes came") if got < size

          found = Digest::SHA256.file(path).hexdigest
          return if found == sha256

          raise NoAnswer.new("#{url} isn't the file that Pinky expects, so it was thrown away. Its SHA-256 is\n  #{found}\nand should be\n  #{sha256}",
                             "don't use that file. Try again, and if it happens again, tell Pinky's maintainers, or install Java yourself.")
        end

        def failed(problem)
          raise NoAnswer.new("#{url} couldn't be fetched: #{problem}.", "check the network, then try again, or install Java yourself.")
        end
      end

      class Download
        # GitHub's releases need one.
        REDIRECTS = 5
      end
    end
  end
end
