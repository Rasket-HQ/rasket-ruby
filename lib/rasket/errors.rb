# frozen_string_literal: true

module Rasket
  # Everything this gem raises on purpose. Rescue it to rescue them all.
  class Error < StandardError; end

  # The three rate-limit headers the API sets on every response, plus retry-after.
  RateLimit = Data.define(:limit, :remaining, :reset_seconds, :retry_after_seconds)

  # One entry of the errors array a validation error may carry.
  ValidationIssue = Data.define(:path, :message)

  # details on the 403 a send gets while its region is still in our sending sandbox.
  SandboxRefusal = Data.define(:recipient, :region, :allowed)

  # details on a refusal whose answer is a different surface; next is "checkout".
  NextStepRefusal = Data.define(:next_step)

  # One pre-send check's verdict.
  EmailCheckResult = Data.define(:code, :status, :title, :message, :block_id)

  # details on the 422 a broadcast send gets when its content fails a pre-send check.
  ChecksRefusal = Data.define(:checks)

  # The API refused the request, or answered with something that was not a Rasket response.
  #
  # name is the stable vocabulary value (Rasket::ErrorNames::VALIDATION_ERROR, NOT_FOUND,
  # RATE_LIMIT_EXCEEDED, ...) and is what a caller branches on. A name newer than this copy of the
  # client is passed through unchanged; "unknown_error" means the body was not ours. source is
  # :client for the one refusal this gem makes on its own: an Idempotency-Key outside 1-256
  # characters, raised before any request is spent.
  class ApiError < Error
    UNKNOWN_ERROR = "unknown_error"

    attr_reader :status_code, :name, :source, :code, :errors, :claimable, :details, :request_id, :rate_limit

    def initialize(status_code:, name:, message:, source:, code: nil, errors: nil, claimable: nil, details: nil,
                   request_id: nil, rate_limit: nil)
      super(message)
      @status_code = status_code
      @name = name
      @source = source
      @code = code
      @errors = errors
      @claimable = claimable
      @details = details
      @request_id = request_id
      @rate_limit = rate_limit
    end
  end

  # The request never got an answer: the connection failed, or the per-attempt timeout elapsed.
  # For a request that was safe to repeat the client has already retried before raising this; for
  # a send without an idempotency key it has not, and whether the email was accepted is unknown.
  class ConnectionError < Error
    attr_reader :reason

    # reason is :network or :timeout.
    def initialize(reason, message)
      super(message)
      @reason = reason
    end
  end

  # The only error Rasket::Webhooks.verify raises. reason says why without parsing a message.
  class WebhookVerificationError < Error
    attr_reader :reason

    def initialize(reason, message)
      super(message)
      @reason = reason
    end
  end
end
