# frozen_string_literal: true

require "json"
require "securerandom"

module Rasket
  # The one request path. Every generated method ends here, so the rules are written once, the
  # same as packages/sdk/src/http.ts in the Node client:
  #
  # 1. User-Agent, always.
  # 2. Idempotency-Key, passed through on the routes that take one, and refused before a request is
  #    spent when its length is outside 1-256 (UTF-16 units, as the API counts). Never generated.
  # 3. The error body, typed, and never a JSON::ParserError for a body that is not JSON.
  # 4. The rate-limit headers read off every response, and bounded retries that repeat only what
  #    is safe to repeat: a GET, or a request carrying an idempotency key.
  #
  # Internal: use Rasket::Client.
  class HttpClient
    DEFAULT_BASE_URL = "https://api.rasket.com"
    MIN_IDEMPOTENCY_KEY = 1
    MAX_IDEMPOTENCY_KEY = 256
    # A quota, not a moment: waiting does not refill it, so these 429s are never retried.
    QUOTA_429 = %w[daily_quota_exceeded monthly_quota_exceeded marketing_quota_exceeded sms_quota_exceeded].freeze
    # encodeURIComponent leaves these alone and escapes every other byte.
    UNRESERVED = /[^A-Za-z0-9\-_.!~*'()]/

    def initialize(api_key:, base_url: nil, user_agent: nil, timeout: 30, retry_attempts: 3, retry_min_delay: 0.5,
                   retry_max_delay: 8.0, transport: nil, sleep: nil, random: nil)
      raise ArgumentError, "rasket: an API key is required." if api_key.nil? || api_key.to_s.empty?

      @api_key = api_key.to_s
      @base_url = (base_url || DEFAULT_BASE_URL).to_s.sub(%r{/+\z}, "")
      own = "rasket-ruby/#{VERSION} ruby/#{RUBY_VERSION}"
      extra = user_agent.to_s.strip
      @user_agent = extra.empty? ? own : "#{own} #{extra}"
      @timeout = timeout.to_f
      @attempts = [1, retry_attempts.to_i].max
      @min_delay = [0.0, retry_min_delay.to_f].max
      @max_delay = [@min_delay, retry_max_delay.to_f].max
      @transport = transport || NetHttpTransport.new
      @sleep = sleep || ->(seconds) { Kernel.sleep(seconds) }
      @random = random || -> { Kernel.rand }
    end

    # What JavaScript's string length counts: an astral character is two units.
    def self.utf16_length(value)
      value.encode(Encoding::UTF_16LE).bytesize / 2
    rescue EncodingError
      value.bytesize
    end

    def self.assert_idempotency_key(key)
      length = utf16_length(key.to_s)
      return if length.between?(MIN_IDEMPOTENCY_KEY, MAX_IDEMPOTENCY_KEY)

      raise ApiError.new(status_code: 400, name: "invalid_idempotency_key", source: :client,
                         message: "Idempotency-Key must be between #{MIN_IDEMPOTENCY_KEY} and #{MAX_IDEMPOTENCY_KEY} characters.")
    end

    # One path segment, escaped like encodeURIComponent: a space is %20, never +.
    def self.segment(value)
      value.to_s.b.gsub(UNRESERVED) { |byte| format("%%%02X", byte.ord) }
    end

    def request(method, path, query: nil, body: nil, has_body: false, file_fields: nil, idempotent: false,
                idempotency_key: nil, timeout: nil)
      key = idempotent ? idempotency_key : nil
      self.class.assert_idempotency_key(key) unless key.nil?

      url = "#{@base_url}#{path}#{query_string(query)}"
      headers = { "Authorization" => "Bearer #{@api_key}", "User-Agent" => @user_agent, "Accept" => "application/json" }
      # Serialised once, before the loop: every attempt sends the same bytes, which is what makes a
      # keyed retry a replay rather than a different payload.
      payload = nil
      if has_body && !file_fields.nil?
        payload, headers["Content-Type"] = multipart(body, file_fields)
      elsif has_body && !body.nil?
        payload = JSON.generate(body)
        headers["Content-Type"] = "application/json"
      end
      headers["Idempotency-Key"] = key.to_s unless key.nil?

      repeatable = method == "GET" || !key.nil?
      attempt = 1
      loop do
        answer = nil
        begin
          answer = @transport.call(method, url, headers, payload, (timeout || @timeout).to_f)
          return success(answer) if answer.status.between?(200, 299)

          failure = error_from(answer)
        rescue ConnectionError => e
          failure = e
        end
        raise failure if !repeatable || attempt >= @attempts

        wait = retry_delay(attempt, answer, failure)
        raise failure if wait.nil?

        @sleep.call(wait)
        attempt += 1
      end
    end

    # Walks a list route a page at a time, passing the last item's id as after. With has_more it
    # stops when that is false; without it (contacts.list) on an empty page.
    def self.paginate(query, mode, &fetch)
      query = (query || {}).transform_keys(&:to_sym)
      unless query[:before].nil?
        raise ApiError.new(status_code: 400, name: "validation_error", source: :client,
                           message: "A paging walk moves forward with after; leave before unset.")
      end

      Enumerator.new do |out|
        loop do
          body = fetch.call(query).body
          items = body.is_a?(Hash) && body[:data].is_a?(Array) ? body[:data] : []
          items.each { |item| out << item }
          more = mode == "has_more" ? (body.is_a?(Hash) && body[:has_more] == true) : !items.empty?
          break if !more || items.empty?

          last = items.last
          unless last.is_a?(Hash) && last[:id].is_a?(String)
            raise ApiError.new(status_code: 0, name: ApiError::UNKNOWN_ERROR, source: :client,
                               message: "A listed item has no id to page from.")
          end

          query = query.merge(after: last[:id])
        end
      end
    end

    private

    def query_string(query)
      return "" if query.nil?

      pairs = query.filter_map do |name, value|
        next if value.nil?

        "#{self.class.segment(name)}=#{self.class.segment(value.to_s)}"
      end
      pairs.empty? ? "" : "?#{pairs.join('&')}"
    end

    # A file field takes the bytes as a String, an IO, or { contents:, filename: }; every other
    # field is sent as text. Nils are left out.
    def multipart(body, file_fields)
      raise ArgumentError, "rasket: a multipart body is a Hash of field names to values." unless body.is_a?(Hash)

      boundary = "rasket-#{SecureRandom.hex(12)}"
      parts = +"".b
      body.each do |name, value|
        next if value.nil?

        field = name.to_s.delete("\"\r\n")
        if file_fields.include?(field)
          contents, filename = file_part(value, field)
          parts << "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{field}\"; filename=\"#{filename}\"\r\n" \
                   "Content-Type: application/octet-stream\r\n\r\n".b << contents.b << "\r\n".b
        else
          parts << "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{field}\"\r\n\r\n".b << value.to_s.b << "\r\n".b
        end
      end
      parts << "--#{boundary}--\r\n".b
      [parts, "multipart/form-data; boundary=#{boundary}"]
    end

    def file_part(value, field)
      if value.is_a?(Hash)
        contents = value[:contents] || value["contents"]
        filename = value[:filename] || value["filename"] || field
        contents = contents.read if contents.respond_to?(:read)
        return [contents.to_s, filename.to_s.delete("\"\r\n")]
      end
      return [value.read.to_s, field] if value.respond_to?(:read)

      [value.to_s, field]
    end

    # How long to wait before the next try, or nil to stop now.
    def retry_delay(attempt, answer, failure)
      return backoff(attempt) if answer.nil?

      name = failure.is_a?(ApiError) ? failure.name : ApiError::UNKNOWN_ERROR
      status = answer.status
      retryable = (status == 429 && !QUOTA_429.include?(name)) ||
                  (status >= 500 && status != 501) ||
                  (status == 409 && name == "concurrent_idempotent_requests")
      return nil unless retryable

      retry_after = integer_header(answer.headers, "retry-after")
      return backoff(attempt) if retry_after.nil?

      retry_after > @max_delay ? nil : retry_after.to_f
    end

    # Full jitter: uniformly random between 0 and the capped exponential ceiling, in seconds.
    def backoff(attempt)
      ceiling = [@max_delay, @min_delay * (2**(attempt - 1))].min
      (@random.call * ceiling * 1000).floor / 1000.0
    end

    def integer_header(headers, name)
      raw = headers[name]
      return nil if raw.nil?

      Float(raw.to_s.strip).to_i
    rescue ArgumentError
      nil
    end

    def rate_limit(headers)
      limit = integer_header(headers, "ratelimit-limit")
      remaining = integer_header(headers, "ratelimit-remaining")
      reset = integer_header(headers, "ratelimit-reset")
      return nil if limit.nil? || remaining.nil? || reset.nil?

      RateLimit.new(limit: limit, remaining: remaining, reset_seconds: reset,
                    retry_after_seconds: integer_header(headers, "retry-after"))
    end

    def success(answer)
      request_id = answer.headers["x-request-id"]
      limits = rate_limit(answer.headers)
      begin
        body = JSON.parse(answer.body, symbolize_names: true)
      rescue JSON::ParserError
        raise ApiError.new(status_code: answer.status, name: ApiError::UNKNOWN_ERROR, source: :server,
                           message: "The server answered #{answer.status} with a body that is not JSON.",
                           request_id: request_id, rate_limit: limits)
      end
      Response.new(body: body, rate_limit: limits, request_id: request_id,
                   idempotent_replayed: answer.headers["idempotent-replayed"] == "true", etag: answer.headers["etag"])
    end

    def error_from(answer)
      request_id = answer.headers["x-request-id"]
      limits = rate_limit(answer.headers)
      body = begin
        JSON.parse(answer.body)
      rescue JSON::ParserError
        nil
      end
      if body.is_a?(Hash) && body["name"].is_a?(String) && body["message"].is_a?(String) && body["statusCode"].is_a?(Integer)
        errors = if body["errors"].is_a?(Array)
                   body["errors"].filter_map do |issue|
                     next unless issue.is_a?(Hash) && issue["path"].is_a?(String) && issue["message"].is_a?(String)

                     ValidationIssue.new(path: issue["path"], message: issue["message"])
                   end
                 end
        return ApiError.new(status_code: body["statusCode"], name: body["name"], message: body["message"], source: :server,
                            code: body["code"].is_a?(Integer) ? body["code"] : nil, errors: errors,
                            claimable: [true, false].include?(body["claimable"]) ? body["claimable"] : nil,
                            details: details(body["details"]), request_id: request_id, rate_limit: limits)
      end
      ApiError.new(status_code: answer.status, name: ApiError::UNKNOWN_ERROR, source: :server,
                   message: "The server answered #{answer.status} without a Rasket error body.",
                   request_id: request_id, rate_limit: limits)
    end

    def details(value)
      return nil unless value.is_a?(Hash)

      if value["recipient"].is_a?(String) && value["region"].is_a?(String) &&
         value["allowed"].is_a?(Array) && value["allowed"].all?(String)
        return SandboxRefusal.new(recipient: value["recipient"], region: value["region"], allowed: value["allowed"])
      end
      return NextStepRefusal.new(next_step: "checkout") if value["next"] == "checkout"

      if value["checks"].is_a?(Array)
        checks = value["checks"].map do |check|
          return nil unless check.is_a?(Hash) && %w[code status title message].all? { |k| check[k].is_a?(String) }

          EmailCheckResult.new(code: check["code"], status: check["status"], title: check["title"],
                               message: check["message"], block_id: check["block_id"].is_a?(String) ? check["block_id"] : nil)
        end
        return ChecksRefusal.new(checks: checks)
      end
      nil
    end
  end
end
