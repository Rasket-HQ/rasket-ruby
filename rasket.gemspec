# frozen_string_literal: true

require_relative "lib/rasket/version"

Gem::Specification.new do |spec|
  spec.name = "rasket"
  spec.version = Rasket::VERSION
  spec.authors = ["Rasket"]
  spec.email = ["info@rasket.com"]
  spec.summary = "The official Ruby client for Rasket: transactional and marketing email, SMS and more."
  spec.description = "The Ruby client for the Rasket email API. Generated from the API's own OpenAPI " \
                     "document, with no dependencies; it retries only what is safe to repeat."
  spec.homepage = "https://www.rasket.com/"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 3.3"
  spec.metadata = {
    "homepage_uri" => "https://www.rasket.com/",
    "source_code_uri" => "https://github.com/Rasket-HQ/rasket-ruby",
    "documentation_uri" => "https://www.rasket.com/docs/sdk/ruby",
    "changelog_uri" => "https://www.rasket.com/docs/sdk/ruby#changelog",
    "bug_tracker_uri" => "https://www.rasket.com/contact",
    "rubygems_mfa_required" => "true"
  }
  spec.files = Dir["lib/**/*.rb", "sig/**/*.rbs"] + %w[README.md CHANGELOG.md LICENSE]
  spec.require_paths = ["lib"]
end
