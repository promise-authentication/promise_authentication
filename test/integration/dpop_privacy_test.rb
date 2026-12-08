require 'test_helper'
require_relative '../oauth2_test_helper'

# The thumbprint of a device key (`jkt`) identifies a device. It is in the
# access token by design (`cnf.jkt`); these tests pin down where else it,
# the id_token and the proof must NOT end up.
class DpopPrivacyTest < ActionDispatch::IntegrationTest
  include Oauth2TestHelper

  EMAIL = 'hello@world.com'.freeze
  PASSWORD = 'secr2t'.freeze
  BROWSER = { 'User-Agent' => 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36' }.freeze

  setup do
    Trust::Certificate.rotate!
    stub_relying_party
    Authentication::Services::Authenticate.new(email: EMAIL, password: PASSWORD).register!
    @device_key = new_device_key
    @jkt = jkt_of(@device_key)
  end

  # Everything Rails logs at the production level (info) while the block runs.
  def logged
    io = StringIO.new
    logger = ActiveSupport::TaggedLogging.new(ActiveSupport::Logger.new(io, level: :info))
    loggers = [Rails, ActionController::Base, ActiveRecord::Base, ActionView::Base]
    previous = loggers.map(&:logger)
    loggers.each { |owner| owner.logger = logger }
    yield
    io.string
  ensure
    loggers.zip(previous) { |owner, old| owner.logger = old }
  end

  test 'a sign-in and an exchange log neither the thumbprint, the id_token, the proof nor the access token' do
    id_token = proof = nil

    log = logged do
      get login_with_relying_party_path(client_id: 'example.com', dpop_jkt: @jkt), headers: BROWSER
      Authentication::RelyingParty.stub :fetch, nil do
        post authenticate_url, headers: BROWSER, params: {
          email: EMAIL, password: PASSWORD, client_id: 'example.com', redirect_uri: 'https://example.com/hello', dpop_jkt: @jkt
        }
      end
      id_token = Rack::Utils.parse_query(URI.parse(response.redirect_url).query).fetch('id_token')
      proof = dpop_proof
      exchange(id_token, dpop: proof)
      assert_response :success
      exchange(id_token, dpop: dpop_proof)
      assert_exchange_refused
    end

    assert_includes log, 'Started GET "/a/example.com?dpop_jkt=[FILTERED]"'
    assert_includes log, 'Token exchange refused: id_token already exchanged for this audience'
    assert_not_includes log, @jkt
    assert_not_includes log, id_token
    assert_not_includes log, id_token.split('.').last
    assert_not_includes log, proof
    assert_not_includes log, response_json.to_s
    assert_not_includes log, JWT.decode(id_token, nil, false).first['sub']
  end

  test 'the visit statistics do not keep the thumbprint' do
    get login_with_relying_party_path(client_id: 'example.com', dpop_jkt: @jkt, nonce: 'n-1'),
        headers: BROWSER.merge('Referer' => "https://example.com/start?dpop_jkt=#{@jkt}")
    Authentication::RelyingParty.stub :fetch, nil do
      post authenticate_url, headers: BROWSER, params: {
        email: EMAIL, password: PASSWORD, client_id: 'example.com', redirect_uri: 'https://example.com/hello', dpop_jkt: @jkt
      }
    end

    assert_operator Ahoy::Visit.count, :>, 0
    assert_operator Ahoy::Event.count, :>, 0
    stored = (Ahoy::Visit.all.map(&:attributes) + Ahoy::Event.all.map(&:attributes) +
              Statistics::SignInEvent.all.map(&:attributes)).to_json
    assert_not_includes stored, @jkt
    assert_not_includes stored, 'dpop_jkt'
  end

  test 'the landing page of a visit keeps its other parameters' do
    scrub = Ahoy::Store.method(:without_device_key)

    assert_equal 'https://p.example/a/example.com?nonce=n-1&prompt=login',
                 scrub.("https://p.example/a/example.com?nonce=n-1&dpop_jkt=#{@jkt}&prompt=login")
    assert_equal 'https://p.example/a/example.com', scrub.("https://p.example/a/example.com?dpop_jkt=#{@jkt}")
    assert_equal 'https://p.example/login?nonce=n-1', scrub.('https://p.example/login?nonce=n-1')
    assert_equal 'https://p.example/bad host', scrub.("https://p.example/bad host?dpop_jkt=#{@jkt}")
    assert_nil scrub.(nil)
  end

  test 'the thumbprint is stored in one place, and only until the id_token has expired' do
    Authentication::RelyingParty.stub :fetch, nil do
      post authenticate_url, params: {
        email: EMAIL, password: PASSWORD, client_id: 'example.com', redirect_uri: 'https://example.com/hello', dpop_jkt: @jkt
      }
    end
    id_token = Rack::Utils.parse_query(URI.parse(response.redirect_url).query).fetch('id_token')
    exchange(id_token)
    assert_response :success

    tables = ActiveRecord::Base.connection.tables - %w[schema_migrations ar_internal_metadata]
    holding = tables.select do |table|
      ActiveRecord::Base.connection.select_all("SELECT * FROM #{table}").rows.flatten.any? { |value| value.to_s.include?(@jkt) }
    end
    assert_equal ['oauth2_id_token_grants'], holding
    assert_not_includes Oauth2::IdTokenGrant.last.inspect, @jkt

    travel Authentication::IdToken::LIFETIME + 1.second do
      Oauth2::IdTokenGrant.sweep_expired!
      assert_equal 0, Oauth2::IdTokenGrant.count
    end
  end

  test 'error reports leave out proofs and thumbprints' do
    blocked = ->(key) { Airbrake::Config.instance.blocklist_keys.any? { |pattern| pattern.match?(key) } }

    %w[HTTP_DPOP DPoP dpop_jkt jkt subject_token id_token access_token].each do |key|
      assert blocked.(key), key
    end
  end
end
