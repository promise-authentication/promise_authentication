require 'test_helper'
require_relative '../oauth2_test_helper'

# The whole path a DPoP client takes: it starts the sign-in with the
# thumbprint of its device key (`dpop_jkt`, RFC 9449 §10), gets an id_token
# in the redirect, and exchanges it at /oauth2/token with a proof by that
# key.
class DpopBoundSignInTest < ActionDispatch::IntegrationTest
  include Oauth2TestHelper

  EMAIL = 'hello@world.com'.freeze
  PASSWORD = 'secr2t'.freeze

  setup do
    Trust::Certificate.rotate!
    stub_relying_party
    Authentication::Services::Authenticate.new(email: EMAIL, password: PASSWORD).register!
    @device_key = new_device_key
    @attacker_key = new_device_key
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
  end

  teardown do
    Rails.cache = @original_cache
  end

  # Signs in at the password form, as the app's browser does, and returns
  # the id_token from the redirect to the relying party.
  def sign_in(**login_configuration)
    Authentication::RelyingParty.stub :fetch, nil do
      post authenticate_url, params: {
        email: EMAIL, password: PASSWORD, client_id: 'example.com', redirect_uri: 'https://example.com/hello'
      }.merge(login_configuration)
    end
    assert_response :redirect
    Rack::Utils.parse_query(URI.parse(response.redirect_url).query).fetch('id_token')
  end

  test 'the device that started the sign-in exchanges the id_token' do
    id_token = sign_in(dpop_jkt: jkt_of(@device_key))

    exchange(id_token)

    assert_response :success
    claims, = decoded_access_token
    assert_equal JWT.decode(id_token, nil, false).first['sub'], claims['sub']
    assert_equal jkt_of(@device_key), claims.dig('cnf', 'jkt')
    assert_equal 'example.com', claims['client_id']
  end

  test 'another device cannot exchange the id_token' do
    id_token = sign_in(dpop_jkt: jkt_of(@device_key))

    exchange(id_token, dpop: dpop_proof(@attacker_key))

    assert_exchange_refused 'invalid_dpop_proof'
  end

  test 'a sign-in without dpop_jkt works as before and its id_token cannot be exchanged' do
    id_token = sign_in

    assert_equal 0, Oauth2::IdTokenGrant.count
    exchange(id_token)
    assert_exchange_refused
  end

  test 'a sign-in with a malformed dpop_jkt still signs in, and nothing can be exchanged' do
    id_token = sign_in(dpop_jkt: 'not-a-thumbprint')

    exchange(id_token)
    assert_exchange_refused
  end

  # The id_token is what every relying party receives today. Binding it
  # must not change it: the key is kept on Promise's side, not in the token
  # that travels in a URL.
  test 'the id_token itself is unchanged by dpop_jkt' do
    plain_claims, plain_header = JWT.decode(sign_in, nil, false)
    bound_claims, bound_header = JWT.decode(sign_in(dpop_jkt: jkt_of(@device_key)), nil, false)

    assert_equal %w[aud exp iat iss jti sub], plain_claims.keys.sort
    assert_equal plain_claims.keys.sort, bound_claims.keys.sort
    assert_equal %w[alg kid], plain_header.keys.sort
    assert_equal plain_header, bound_header
    assert_not_includes bound_claims.to_json, jkt_of(@device_key)
  end

  test 'dpop_jkt is carried from the login screen to the hand-off' do
    jkt = jkt_of(@device_key)
    Authentication::RelyingParty.stub :fetch, nil do
      post authenticate_url, params: { email: EMAIL, password: PASSWORD, remember_me: 1 }

      get login_with_relying_party_path(client_id: 'example.com', dpop_jkt: jkt)
      assert_redirected_to confirm_path(client_id: 'example.com', dpop_jkt: jkt)

      follow_redirect!
      assert_select %(form[action*="go_to"][action*="dpop_jkt=#{jkt}"])
    end
  end
end
