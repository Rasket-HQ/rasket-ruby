# frozen_string_literal: true

module Rasket
  # What every method returns. body is the parsed JSON with symbol keys; for a list route it is the
  # { object:, has_more:, data: } envelope. rate_limit is nil only when the answer did not come
  # from the API. request_id is x-request-id: quote it when asking about a request.
  Response = Data.define(:body, :rate_limit, :request_id, :idempotent_replayed, :etag)
end
