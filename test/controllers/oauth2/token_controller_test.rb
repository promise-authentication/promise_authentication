require 'test_helper'
require_relative '../../oauth2_test_helper'

class Oauth2::TokenControllerTest < ActionDispatch::IntegrationTest
  include Oauth2TestHelper

  setup do
    Trust::Certificate.rotate!
    stub_relying_party
    @device_key = new_device_key
    @id_token = issue_id_token
  end

  test 'exchanges an id_token for a DPoP-bound access token' do
    exchange(@id_token)

    assert_response :success
    body = response_json
    assert_equal ACCESS_TOKEN_TYPE, body['issued_token_type']
    assert_equal 'DPoP', body['token_type'], 'a DPoP-bound access token is not a Bearer token (RFC 9449 §5)'
    assert_equal 'no-store', response.headers['Cache-Control']
    assert_equal 'no-cache', response.headers['Pragma']
    assert_equal 120, body['expires_in']
    assert_nil body['refresh_token'], 'Promise issues no refresh tokens'

    decoded, header = decoded_access_token

    assert header['kid'], 'access token must include kid'
    assert_equal 'at+jwt', header['typ']
    assert_equal API, decoded['aud']
    assert_equal 'user-abc', decoded['sub']
    assert_equal ISSUER, decoded['iss']
    assert_equal 'example.com', decoded['client_id']
    assert_equal 120, decoded['exp'] - decoded['iat']
    assert decoded['jti']
    assert_equal jkt_of(@device_key), decoded.dig('cnf', 'jkt')
  end

  test 'issued access token verifies against published JWKS' do
    exchange(@id_token)
    access_token = response_json['access_token']

    get '/.well-known/jwks.json'
    jwks = JSON.parse(response.body)

    decoded, _header = JWT.decode(
      access_token,
      nil,
      true,
      algorithms: ['ES512'],
      jwks: { keys: jwks['keys'] }
    )

    assert_equal 'user-abc', decoded['sub']
  end

  test 'the same id_token is exchanged once for each audience' do
    exchange(@id_token, audience: API)
    assert_response :success
    exchange(@id_token, audience: KMS)
    assert_response :success

    assert_equal KMS, decoded_access_token.first['aud']
  end

  test 'an id_token issued just before a certificate rotation is still accepted' do
    Trust::Certificate.rotate!

    exchange(@id_token)

    assert_response :success
  end

  test 'rejects a subject_token that is not a JWT' do
    exchange('not-a-jwt')

    assert_exchange_refused
  end

  test 'rejects request with missing audience' do
    exchange(@id_token, audience: nil)

    assert_exchange_refused 'invalid_request'
    assert_match(/audience/, response_json['error_description'])
  end

  test 'rejects an audience that is not a single string' do
    exchange(@id_token, audience: [API, KMS])

    assert_exchange_refused 'invalid_request'
  end

  test 'rejects request with missing subject_token' do
    exchange(nil)

    assert_exchange_refused 'invalid_request'
    assert_match(/subject_token/, response_json['error_description'])
  end

  test 'rejects request with unsupported grant_type' do
    exchange(@id_token, grant_type: 'authorization_code')

    assert_exchange_refused 'invalid_request'
  end

  test 'rejects request with unsupported subject_token_type' do
    exchange(@id_token, subject_token_type: ACCESS_TOKEN_TYPE)

    assert_exchange_refused 'invalid_request'
  end

  test 'accepts requested_token_type access_token and nothing else' do
    exchange(@id_token, requested_token_type: 'urn:ietf:params:oauth:token-type:refresh_token')
    assert_exchange_refused 'invalid_request'

    exchange(@id_token, requested_token_type: ACCESS_TOKEN_TYPE)
    assert_response :success
  end

  test 'rejects delegation with an actor_token' do
    exchange(@id_token, actor_token: @id_token)

    assert_exchange_refused 'invalid_request'
  end

  test 'rejects request with missing DPoP header' do
    exchange(@id_token, dpop: nil)

    assert_exchange_refused 'invalid_dpop_proof'
  end

  test 'rejects DPoP proof with wrong htm' do
    exchange(@id_token, dpop: dpop_proof(htm: 'GET'))

    assert_exchange_refused 'invalid_dpop_proof'
  end

  test 'rejects DPoP proof with wrong htu' do
    exchange(@id_token, dpop: dpop_proof(htu: 'https://elsewhere.example/oauth2/token'))

    assert_exchange_refused 'invalid_dpop_proof'
  end

  test 'rejects replayed DPoP jti' do
    proof = dpop_proof
    exchange(@id_token, audience: API, dpop: proof)
    assert_response :success

    exchange(@id_token, audience: KMS, dpop: proof)
    assert_exchange_refused 'invalid_dpop_proof'
  end

  test 'a replayed proof is refused by another process too: the record is in the database' do
    proof = dpop_proof
    exchange(@id_token, audience: API, dpop: proof)
    assert_response :success

    jti = JWT.decode(proof, nil, false).first['jti']
    assert Oauth2::SingleUse.exists?(key_digest: Oauth2::SingleUse.digest("dpop-proof:#{jti}"))
  end

  test 'a refused request does not use its proof up' do
    proof = dpop_proof
    exchange(@id_token, audience: 'https://other.example.com', dpop: proof)
    assert_exchange_refused 'invalid_target'

    exchange(@id_token, dpop: proof)
    assert_response :success
  end

  test 'nobody writes replay records without a valid id_token and its key' do
    exchange(promise_signed(id_token_claims))
    exchange(@id_token, dpop: dpop_proof(new_device_key))
    exchange('not-a-jwt')

    assert_equal 0, Oauth2::SingleUse.count
  end

  test 'accepts a proof for the endpoint at the public address of Promise' do
    exchange(@id_token, dpop: dpop_proof(htu: 'https://promiseauthentication.org/oauth2/token'))

    assert_response :success
  end

  # In production the request's own URL follows the Host header (and
  # X-Forwarded-Host), which the caller chooses.
  test 'in production a proof for another host is refused, whatever host the request names' do
    Rails.stub :env, ActiveSupport::EnvironmentInquirer.new('production') do
      exchange(@id_token, dpop: dpop_proof(htu: TOKEN_URL))
      assert_exchange_refused 'invalid_dpop_proof'

      exchange(@id_token, dpop: dpop_proof(htu: 'https://promiseauthentication.org/oauth2/token'))
      assert_response :success
    end
  end

  test 'a proof with a private key in its header is refused' do
    private_jwk = public_jwk(@device_key).merge('d' => Base64.urlsafe_encode64(@device_key.private_key.to_s(2), padding: false))

    exchange(@id_token, dpop: dpop_proof(jwk: private_jwk))

    assert_exchange_refused 'invalid_dpop_proof'
  end

  test 'two DPoP headers are refused' do
    exchange(@id_token, dpop: "#{dpop_proof}, #{dpop_proof}")

    assert_exchange_refused 'invalid_dpop_proof'
  end

  test 'requests from one address are limited' do
    60.times { exchange('not-a-jwt') }
    assert_exchange_refused

    exchange(@id_token)
    assert_response :too_many_requests
    assert_equal '60', response.headers['Retry-After']

    travel 1.minute + 1.second do
      exchange(@id_token)
      assert_response :success
    end
  end

  test 'a request refused for its proof does not use the exchange up' do
    exchange(@id_token, dpop: dpop_proof(htm: 'GET'))
    assert_exchange_refused 'invalid_dpop_proof'

    exchange(@id_token)
    assert_response :success
  end

  test 'refuses an audience the relying party has not registered' do
    exchange(@id_token, audience: 'https://other.example.com')

    assert_exchange_refused 'invalid_target'
  end

  test 'a refused audience does not use the exchange up' do
    exchange(@id_token, audience: 'https://other.example.com')
    assert_exchange_refused 'invalid_target'

    exchange(@id_token, audience: API)
    assert_response :success
  end

  test 'answers 503 while the relying party cannot be reached' do
    stub_request(:get, 'https://example.com/.well-known/promise.json').to_return(status: 503)

    exchange(@id_token)

    assert_exchange_refused 'temporarily_unavailable', status: :service_unavailable

    stub_relying_party
    exchange(@id_token)
    assert_response :success
  end

  test 'answers the CORS preflight' do
    process :options, '/oauth2/token', headers: { 'Origin' => 'https://example.com' }

    assert_response :no_content
    assert_equal 'https://example.com', response.headers['Access-Control-Allow-Origin']
    assert_equal 'POST, OPTIONS', response.headers['Access-Control-Allow-Methods']
  end

  test 'sends no CORS headers without an Origin' do
    exchange(@id_token)

    assert_nil response.headers['Access-Control-Allow-Origin']
  end
end
