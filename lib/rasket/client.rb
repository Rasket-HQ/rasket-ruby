# frozen_string_literal: true

module Rasket
  # The Rasket API client.
  #
  # api_key is the rk_... key, sent as Authorization: Bearer. base_url is the origin, or origin
  # plus prefix (https://<deployment-host>/api/v1). user_agent is appended to the client's own
  # (rasket-ruby/<version>), never a replacement. timeout is seconds per attempt. retry_attempts
  # counts the first try; a retry-after above retry_max_delay is not waited for. transport is any
  # object with call(method, url, headers, body, timeout) returning a Rasket::TransportResponse.
  class Client
    include ClientResources

    def initialize(api_key:, base_url: nil, user_agent: nil, timeout: 30, retry_attempts: 3, retry_min_delay: 0.5,
                   retry_max_delay: 8.0, transport: nil, sleep: nil, random: nil)
      http = HttpClient.new(api_key: api_key, base_url: base_url, user_agent: user_agent, timeout: timeout,
                            retry_attempts: retry_attempts, retry_min_delay: retry_min_delay,
                            retry_max_delay: retry_max_delay, transport: transport, sleep: sleep, random: random)
      init_resources(http)
    end
  end
end
