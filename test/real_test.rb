# frozen_string_literal: true

require "test_helper"

# Sends one email through the real API and reads it back. Runs only when RASKET_REAL_API_KEY,
# RASKET_REAL_FROM (an address on a verified domain) and RASKET_REAL_TO (an address the key's
# project may send to) are all set; skipped everywhere else, CI included. RASKET_REAL_BASE_URL
# points it at another deployment.
class RealTest < Minitest::Test
  def test_real_send
    key, from, to = ENV.values_at("RASKET_REAL_API_KEY", "RASKET_REAL_FROM", "RASKET_REAL_TO")
    if [key, from, to].any? { |v| v.nil? || v.empty? }
      skip "Set RASKET_REAL_API_KEY, RASKET_REAL_FROM and RASKET_REAL_TO to run against the real API."
    end

    base = ENV.fetch("RASKET_REAL_BASE_URL", nil)
    client = Rasket::Client.new(api_key: key, base_url: base.to_s.empty? ? nil : base, user_agent: "rasket-ruby-real-test")
    sent = client.emails.send({ from: from, to: [to], subject: "rasket-ruby real test",
                                text: "Sent by the Ruby client's gated real test." },
                              idempotency_key: "rasket-ruby-real-#{Time.now.utc.strftime('%Y%m%dT%H%M%S')}")
    read = client.emails.get(sent.body[:id])
    assert_equal sent.body[:id], read.body[:id]
  end
end
