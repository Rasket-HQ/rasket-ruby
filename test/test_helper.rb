# frozen_string_literal: true

require "json"
require "minitest/autorun"
require "rasket"

# Answers with canned responses in order (the last one repeats) and records every request.
class FakeTransport
  attr_reader :requests

  def initialize(answers)
    @answers = answers
    @requests = []
  end

  def self.json(status, body, headers = {})
    Rasket::TransportResponse.new(status: status, headers: headers, body: JSON.generate(body))
  end

  def call(method, url, headers, body, _timeout)
    @requests << { method: method, url: url, headers: headers, body: body }
    answer = @answers[[@requests.size, @answers.size].min - 1]
    raise answer if answer.is_a?(Exception)

    answer
  end
end

module Support
  module_function

  def testdata(file)
    JSON.parse(File.read(File.join(__dir__, "..", "testdata", file)))
  end

  # A client on a fake transport, with the API prefix, sleeps recorded and the jitter at 0.5.
  def client(answers = [FakeTransport.json(200, {})], **options)
    transport = FakeTransport.new(answers)
    sleeps = []
    client = Rasket::Client.new(api_key: "rk_test", base_url: "https://deployment.example/api/v1", transport: transport,
                                sleep: ->(seconds) { sleeps << seconds }, random: -> { 0.5 }, **options)
    [client, transport, sleeps]
  end
end
