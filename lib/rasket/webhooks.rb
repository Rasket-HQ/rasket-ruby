# frozen_string_literal: true

require "json"
require "openssl"

module Rasket
  # Verify a Rasket webhook signature, the same five steps @rasket/webhook-verify runs:
  #
  # 1. require svix-id, svix-timestamp, svix-signature
  # 2. reject if |now - timestamp| > 300 s
  # 3. expected = base64(hmac_sha256(base64decode(secret without whsec_), "{id}.{timestamp}.{body}"))
  # 4. for each "v1,<sig>" in svix-signature: constant-time compare
  # 5. any match: the parsed body; none: Rasket::WebhookVerificationError
  #
  # The body must be the raw request body: request.raw_post in Rails, request.body.read in Rack or
  # Sinatra, never params.
  module Webhooks
    REPLAY_TOLERANCE_SECONDS = 300

    module_function

    # Verify one delivery and return its parsed payload (symbol keys). headers is any Hash of
    # header names in any casing, or a Rack env (HTTP_SVIX_ID).
    def verify(raw_body, headers, secret, now: nil, tolerance_seconds: REPLAY_TOLERANCE_SECONDS)
      id = header(headers, "svix-id")
      raise WebhookVerificationError.new(:missing_id, "Missing svix-id header.") if id.nil?

      timestamp = header(headers, "svix-timestamp")
      raise WebhookVerificationError.new(:missing_timestamp, "Missing svix-timestamp header.") if timestamp.nil?

      signature = header(headers, "svix-signature")
      raise WebhookVerificationError.new(:missing_signature, "Missing svix-signature header.") if signature.nil?

      sent_at = begin
        Float(timestamp.strip)
      rescue ArgumentError
        nil
      end
      if sent_at.nil? || !sent_at.finite?
        raise WebhookVerificationError.new(:invalid_timestamp, "svix-timestamp is not a Unix timestamp.")
      end

      now_seconds = (now || Time.now).to_i
      if now_seconds - sent_at > tolerance_seconds
        raise WebhookVerificationError.new(:timestamp_too_old, "svix-timestamp is outside the window.")
      end
      if sent_at - now_seconds > tolerance_seconds
        raise WebhookVerificationError.new(:timestamp_too_new, "svix-timestamp is in the future.")
      end

      body = raw_body.to_s
      expected = OpenSSL::HMAC.digest("SHA256", signing_key(secret), "#{id}.#{timestamp}.".b + body.b)
      unless matches?(signature, expected)
        raise WebhookVerificationError.new(:no_matching_signature, "No signature in svix-signature matches the body.")
      end

      begin
        JSON.parse(body, symbolize_names: true)
      rescue JSON::ParserError
        raise WebhookVerificationError.new(:invalid_payload, "The signed body is not valid JSON.")
      end
    end

    def header(headers, name)
      lowered = name.downcase
      rack = "HTTP_#{name.upcase.tr('-', '_')}"
      headers.each do |key, value|
        next unless key.to_s.downcase == lowered || key.to_s == rack

        return value.is_a?(Array) ? value.first&.to_s : value&.to_s
      end
      nil
    end

    # The key bytes behind a whsec_ secret. unpack1("m") is base64 without the base64 gem (bundled,
    # not default, since Ruby 3.4) and takes a secret pasted without its padding.
    def signing_key(secret)
      body = secret.to_s.delete_prefix("whsec_")
      body.unpack1("m")
    end

    def matches?(header, expected)
      # Every candidate of the right length is compared, and the loop does not stop at the first
      # match, so the number of comparisons does not depend on which one matched.
      matched = false
      header.split(" ").each do |part|
        version, value = part.split(",", 2)
        next if version != "v1" || value.nil? || value.empty?

        candidate = value.unpack1("m")
        next if candidate.bytesize != expected.bytesize

        matched = true if OpenSSL.fixed_length_secure_compare(candidate, expected)
      end
      matched
    end

    private_class_method :header, :signing_key, :matches?
  end
end
