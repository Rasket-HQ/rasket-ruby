# frozen_string_literal: true

# The Rasket Ruby client. The resources are generated from the API's own OpenAPI document; the
# request path (Rasket::HttpClient) is written once, with the same rules as the Node and Python
# clients.
#
#   rasket = Rasket::Client.new(api_key: ENV.fetch("RASKET_API_KEY"))
#   sent = rasket.emails.send(
#     { from: "Acme <billing@acme.example>", to: ["ronald.williams@example.com"],
#       subject: "Your receipt", html: "<p>Thanks.</p>" },
#     idempotency_key: "receipt-1042"
#   )
#   sent.body[:id]
module Rasket
end

require_relative "rasket/version"
require_relative "rasket/errors"
require_relative "rasket/response"
require_relative "rasket/transport"
require_relative "rasket/http_client"
require_relative "rasket/webhooks"
require_relative "rasket/generated/error_names"
require_relative "rasket/generated/resources"
require_relative "rasket/client"
