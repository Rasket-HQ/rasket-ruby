# frozen_string_literal: true

require "test_helper"

class WebhooksAndPagingTest < Minitest::Test
  WEBHOOKS = Support.testdata("vectors.json")["webhooks"]

  WEBHOOKS["cases"].each_with_index do |c, index|
    define_method("test_webhook_#{index}_#{c['name'].gsub(/\W+/, '_')}") do
      secret = c["secret"] || WEBHOOKS["secret"]
      if c["expect"] == "ok"
        payload = Rasket::Webhooks.verify(c["body"], c["headers"], secret, now: Time.at(c["nowSeconds"]))
        assert_equal JSON.parse(c["body"], symbolize_names: true), payload
      else
        error = assert_raises(Rasket::WebhookVerificationError) do
          Rasket::Webhooks.verify(c["body"], c["headers"], secret, now: Time.at(c["nowSeconds"]))
        end
        assert_equal c["expect"].to_sym, error.reason
      end
    end
  end

  def test_a_rack_env_works_as_headers
    env = { "HTTP_SVIX_ID" => WEBHOOKS["id"], "HTTP_SVIX_TIMESTAMP" => WEBHOOKS["timestamp"], "HTTP_SVIX_SIGNATURE" => WEBHOOKS["signature"] }
    payload = Rasket::Webhooks.verify(WEBHOOKS["payload"], env, WEBHOOKS["secret"], now: Time.at(WEBHOOKS["timestamp"].to_i))
    assert_equal 2_432_232_314, payload[:test]
  end

  def test_paging_with_has_more
    client, transport, = Support.client([
      FakeTransport.json(200, { object: "list", has_more: true, data: [{ id: "d1" }, { id: "d2" }] }),
      FakeTransport.json(200, { object: "list", has_more: false, data: [{ id: "d3" }] })
    ])
    assert_equal %w[d1 d2 d3], client.domains.list_all(query: { limit: 2 }).map { |d| d[:id] }
    assert_equal "https://deployment.example/api/v1/domains?limit=2&after=d2", transport.requests[1][:url]
  end

  def test_paging_until_an_empty_page
    client, transport, = Support.client([
      FakeTransport.json(200, { object: "list", data: [{ id: "c1" }] }),
      FakeTransport.json(200, { object: "list", data: [] })
    ])
    assert_equal 1, client.contacts.list_all.to_a.size
    assert_equal 2, transport.requests.size
  end

  def test_paging_refuses_before
    client, = Support.client
    assert_raises(Rasket::ApiError) { client.domains.list_all(query: { before: "d9" }) }
  end
end
