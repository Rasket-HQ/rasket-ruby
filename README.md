# rasket

[Rasket](https://www.rasket.com/) is one platform for transactional email, marketing email, SMS, sign-up forms, automations and free business email with Rasket Mail.

The `rasket` gem is its official Ruby client: transactional sends, domains, contacts, segments,
broadcasts, webhooks and suppressions. Generated from the API's own OpenAPI document, Ruby 3.3+,
with no dependencies. RBS signatures ship in `sig/`.

```sh
gem install rasket
```

```ruby
require "rasket"

rasket = Rasket::Client.new(api_key: ENV.fetch("RASKET_API_KEY"), user_agent: "acme-billing/1.0")

sent = rasket.emails.send(
  {
    from: "Acme <billing@acme.example>",
    to: ["ronald.williams@example.com"],
    subject: "Your receipt",
    html: "<p>Thanks.</p>"
  },
  idempotency_key: "receipt-1042"
)

puts sent.body[:id]
```

Docs: [rasket.com/docs/sdk/ruby](https://www.rasket.com/docs/sdk/ruby).

## What every call returns

A `Rasket::Response`, or an error:

```ruby
result = rasket.emails.get(email_id)

result.body                # the parsed JSON body, symbol keys
result.rate_limit          # #<data Rasket::RateLimit limit=10, remaining=9, reset_seconds=1, ...>
result.request_id          # the x-request-id to quote when asking about a request
result.idempotent_replayed # true when this answers an earlier request with the same key
```

## The surface

`rasket.emails`, `batch`, `domains`, `contacts`, `segments`, `broadcasts`, `webhooks` and
`suppressions`, with the Node client's methods in snake_case: `rasket.webhooks.rotate_secret(id)`,
`rasket.emails.receiving.attachments.list(email_id)`. Path parameters come first, then the body
Hash (symbol or string keys); a query is `query:`, an idempotency key `idempotency_key:` where the
route takes one, and every method takes `timeout:`. A `nil` in a body is sent as `null`.

Every list method that pages has an `_all` twin, an Enumerator over every page:

```ruby
rasket.domains.list_all.each { |domain| puts domain[:name] }
```

## Errors

```ruby
begin
  rasket.emails.send(message)
rescue Rasket::ApiError => e
  case e.name
  when Rasket::ErrorNames::VALIDATION_ERROR then e.errors # [ValidationIssue(path:, message:)]
  when Rasket::ErrorNames::RATE_LIMIT_EXCEEDED then e.rate_limit&.retry_after_seconds
  else raise # e.status_code, e.message, e.request_id
  end
rescue Rasket::ConnectionError => e
  e.reason # :network or :timeout; no answer arrived
end
```

## Retries

Only what is safe to repeat is retried: a `GET`, or a send carrying an idempotency key. The client
retries a network error, a `429 rate_limit_exceeded` (never a quota), a `5xx` other than `501`, and
`409 concurrent_idempotent_requests`; it obeys `retry-after` up to the longest wait and otherwise
backs off with jitter. `timeout:` (seconds per attempt, default 30), `retry_attempts:` (3),
`retry_min_delay:` (0.5) and `retry_max_delay:` (8) tune it.

## Webhooks

```ruby
# Rails
def create
  event = Rasket::Webhooks.verify(request.raw_post, request.headers, ENV.fetch("RASKET_WEBHOOK_SECRET"))
  handle(event)
  head :ok
rescue Rasket::WebhookVerificationError
  head :bad_request
end
```

Documentation: <https://www.rasket.com/docs/sdk/ruby>. MIT licensed.
