# frozen_string_literal: true

require "net/http"
require "openssl"
require "uri"

module Rasket
  # One raw answer from a transport. headers has lower-cased names.
  TransportResponse = Data.define(:status, :headers, :body)

  # The default transport, over Net::HTTP. Any object with the same call method can be passed as
  # transport: to the client instead.
  class NetHttpTransport
    NETWORK_ERRORS = [SocketError, SystemCallError, IOError, EOFError, OpenSSL::SSL::SSLError,
                      Net::HTTPBadResponse, Net::ProtocolError].freeze
    TIMEOUT_ERRORS = [Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout].freeze

    def call(method, url, headers, body, timeout)
      uri = URI.parse(url)
      request = Net::HTTPGenericRequest.new(method, !body.nil?, true, uri.request_uri, headers)
      request.body = body unless body.nil?
      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https", open_timeout: timeout,
                                                     read_timeout: timeout, write_timeout: timeout) do |http|
        http.request(request)
      end
      received = {}
      response.each_header { |name, value| received[name.downcase] = value }
      TransportResponse.new(status: response.code.to_i, headers: received, body: response.body.to_s)
    rescue *TIMEOUT_ERRORS
      raise ConnectionError.new(:timeout, "No response within #{(timeout * 1000).round} ms.")
    rescue *NETWORK_ERRORS => e
      raise ConnectionError.new(:network, "Could not reach #{url}: #{e.message}")
    end
  end
end
