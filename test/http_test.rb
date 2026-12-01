# frozen_string_literal: true

require "test_helper"

# The request rules, driven by the shared cases in testdata/vectors.json.
class HttpTest < Minitest::Test
  VECTORS = Support.testdata("vectors.json")

  VECTORS["retry"].each_with_index do |c, index|
    define_method("test_retry_#{index}_#{c['name'].gsub(/\W+/, '_')}") do
      answers = c["responses"].map do |r|
        Rasket::TransportResponse.new(status: r["status"], headers: r["headers"] || {}, body: r["raw"] || JSON.generate(r["body"]))
      end
      client, transport, sleeps = Support.client(answers)
      key = c["keyed"] ? { idempotency_key: "key-1" } : {}
      error = nil
      begin
        if c["method"] == "GET"
          client.emails.get("e1")
        else
          client.emails.send({ to: "a@example.com", subject: "Hello" }, **key)
        end
      rescue Rasket::ApiError => e
        error = e
      end
      assert_equal c["attempts"], transport.requests.size
      assert_equal(c["sleepsMs"].map { |ms| ms / 1000.0 }, sleeps)
      bodies = transport.requests.map { |r| r[:body] }
      assert_equal [bodies.first], bodies.uniq, "a retry sent different bytes"
      if c["outcome"] == "ok"
        assert_nil error
      else
        refute_nil error
        assert_equal c["errorName"], error.name
        assert_equal c["statusCode"], error.status_code if c["statusCode"]
      end
    end
  end

  VECTORS["errors"].each_with_index do |c, index|
    define_method("test_error_#{index}_#{c['name'].gsub(/\W+/, '_')}") do
      headers = { "x-request-id" => "req_1", "ratelimit-limit" => "10", "ratelimit-remaining" => "9", "ratelimit-reset" => "1" }
      client, = Support.client([FakeTransport.json(c["status"], c["body"], headers)])
      error = assert_raises(Rasket::ApiError) { client.emails.get("e1") }
      expect = c["expect"]
      assert_equal [expect["statusCode"], expect["name"], expect["message"]], [error.status_code, error.name, error.message]
      assert_equal [:server, "req_1", 9], [error.source, error.request_id, error.rate_limit.remaining]
      expect["code"].nil? ? assert_nil(error.code) : assert_equal(expect["code"], error.code)
      expect["claimable"].nil? ? assert_nil(error.claimable) : assert_equal(expect["claimable"], error.claimable)
      if expect["errors"]
        assert_equal(expect["errors"].map { |e| [e["path"], e["message"]] }, error.errors.map { |e| [e.path, e.message] })
      end
      case expect["details"]
      when "sandbox" then assert_equal expect["recipient"], error.details.recipient
      when "checks" then assert_equal expect["checks"], error.details.checks.size
      when "checkout" then assert_instance_of Rasket::NextStepRefusal, error.details
      else assert_nil error.details
      end
    end
  end

  def test_idempotency_key_length_is_counted_in_utf16_units
    VECTORS["idempotencyKey"].each do |c|
      client, transport, = Support.client
      if c["valid"]
        client.emails.send({ to: "a@example.com" }, idempotency_key: c["key"])
        assert_equal c["key"], transport.requests.first[:headers]["Idempotency-Key"]
      else
        error = assert_raises(Rasket::ApiError) { client.emails.send({ to: "a@example.com" }, idempotency_key: c["key"]) }
        assert_equal ["invalid_idempotency_key", :client], [error.name, error.source]
        assert_empty transport.requests
      end
    end
  end

  def test_headers_body_and_response
    headers = { "x-request-id" => "req_9", "idempotent-replayed" => "true", "etag" => '"v2"',
                "ratelimit-limit" => "10", "ratelimit-remaining" => "8", "ratelimit-reset" => "1" }
    client, transport, = Support.client([FakeTransport.json(200, { id: "e1" }, headers)], user_agent: "acme-billing/1.0")
    sent = client.emails.send({ from: "a@acme.example", "to" => ["b@example.com"] }, idempotency_key: "receipt-1")
    request = transport.requests.first
    assert_equal "Bearer rk_test", request[:headers]["Authorization"]
    assert_match(%r{\Arasket-ruby/#{Regexp.escape(Rasket::VERSION)} ruby/\S+ acme-billing/1\.0\z}, request[:headers]["User-Agent"])
    assert_equal '{"from":"a@acme.example","to":["b@example.com"]}', request[:body]
    assert_equal ["e1", "req_9", true, '"v2"', 8], [sent.body[:id], sent.request_id, sent.idempotent_replayed, sent.etag, sent.rate_limit.remaining]
  end

  def test_nil_reaches_the_wire
    client, transport, = Support.client
    client.contacts.update("c1", { phone: nil })
    assert_equal '{"phone":null}', transport.requests.first[:body]
  end

  def test_query_leaves_out_nils_and_spells_booleans
    client, transport, = Support.client([FakeTransport.json(200, { object: "list", data: [], has_more: false })])
    client.domains.list(query: { limit: 5, after: nil })
    assert_equal "https://deployment.example/api/v1/domains?limit=5", transport.requests[0][:url]
    client.contacts.list(query: { segment_id: "a b", unsubscribed: false })
    assert_equal "https://deployment.example/api/v1/contacts?segment_id=a%20b&unsubscribed=false", transport.requests[1][:url]
  end

  def test_multipart_sends_the_file_and_the_fields
    client, transport, = Support.client
    client.contacts.imports.create({ file: "email\nx@example.com\n", on_conflict: "upsert" })
    body = transport.requests.first[:body]
    assert_includes body, "name=\"file\"; filename=\"file\"\r\nContent-Type: application/octet-stream\r\n\r\nemail\nx@example.com\n"
    assert_includes body, "name=\"on_conflict\"\r\n\r\nupsert\r\n"
  end

  def test_a_network_failure_is_a_connection_error_after_retries
    client, transport, = Support.client([Rasket::ConnectionError.new(:network, "down")])
    error = assert_raises(Rasket::ConnectionError) { client.emails.get("e1") }
    assert_equal :network, error.reason
    assert_equal 3, transport.requests.size
  end

  def test_an_api_key_is_required
    assert_raises(ArgumentError) { Rasket::Client.new(api_key: "") }
  end
end
