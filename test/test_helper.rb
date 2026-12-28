ENV['RAILS_ENV'] ||= 'test'

require_relative 'start_coverage'

require_relative '../config/environment'
require 'rails/test_help'
require 'minitest/mock'
require 'webmock/minitest'

WebMock.disable_net_connect!(allow_localhost: true)

class ActiveSupport::TestCase
  # Run tests in parallel with specified workers
  parallelize(workers: :number_of_processors)

  parallelize_setup do |worker|
    SimpleCov.command_name "#{SimpleCov.command_name}-#{worker}"
  end

  parallelize_teardown do |_worker|
    SimpleCov.result
  end

  # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
  # fixtures :all

  # Add more helper methods to be used by all tests here...
  setup do
    # The test env's cache is a null store, which never limits. A fresh
    # MemoryStore per test runs every test against live rate limits, so
    # normal flows prove they stay under them.
    RateLimitConcern.store = ActiveSupport::Cache::MemoryStore.new

    # Every party's host resolves to one public address, without DNS.
    # WebMock answers the requests, so nothing connects to it.
    Authentication::RelyingParty.resolver = ->(_host) { ['93.184.215.14'] }
    Authentication::RelyingParty.public_destinations_only = true

    @old_domain = ENV['PROMISE_KEY_REGISTRY_API_ROOT']
    ENV['PROMISE_KEY_REGISTRY_API_ROOT'] = "https://somewhere.nice"
    @old_registry_secret = ENV['PROMISE_KEY_REGISTRY_API_SECRET']
    ENV['PROMISE_KEY_REGISTRY_API_SECRET'] = 'registry-secret'
    key_site = ENV['PROMISE_KEY_REGISTRY_API_ROOT']
    key = RbNaCl::PrivateKey.generate
    stub_request(:post, "#{key_site}/key_pairs.json").
    with(
      body: "{}",
      headers: {
     'Accept'=>'*/*',
     'Accept-Encoding'=>'gzip;q=1.0,deflate;q=0.6,identity;q=0.3',
     'Content-Type'=>'application/json',
     'Authorization'=>'Bearer registry-secret',
     'User-Agent'=>'Ruby'
      }).
      to_return(status: 200, body: "{\"public_key\":\"#{Base64.strict_encode64(key.public_key)}\"}", headers: {})


      stub_request(:get, "#{key_site}/key_pairs/#{CGI.escape Base64.strict_encode64(key.public_key)}.json").
      with(
        headers: {
          'Accept'=>'application/json',
          'Accept-Encoding'=>'gzip;q=1.0,deflate;q=0.6,identity;q=0.3',
          'Authorization'=>'Bearer registry-secret',
          'User-Agent'=>'Ruby'
        }).
        to_return(status: 200, body: "{\"private_key\": \"#{Base64.strict_encode64(key)}\"}", headers: {})


      # Not pinned to headers: the Faraday User-Agent changes with every upgrade.
      stub_request(:get, "https://example.com/.well-known/promise.json").
        to_return(status: 200, body: "", headers: {})
  end

  # The recovery token as the user gets it: from the link in the last mail.
  # The database only holds its digest.
  def recovery_token_from_last_mail
    ActionMailer::Base.deliveries.last.text_part.body.to_s[%r{/tokens/([^/?\s]+)/recoveries}, 1]
  end

  teardown do
    RateLimitConcern.store = nil
    ENV['PROMISE_KEY_REGISTRY_API_ROOT'] = @old_domain
    ENV['PROMISE_KEY_REGISTRY_API_SECRET'] = @old_registry_secret
  end
end
