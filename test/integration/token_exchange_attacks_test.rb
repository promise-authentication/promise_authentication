require 'test_helper'
require_relative '../oauth2_test_helper'

# Regression tests for the security review of the DPoP project (2026-12-03),
# finding C3: "Promise's token exchange accepts any Promise-signed JWT as
# the subject". Each test is an attack that worked before the fix.
class TokenExchangeAttacksTest < ActionDispatch::IntegrationTest
  include Oauth2TestHelper

  setup do
    Trust::Certificate.rotate!
    @device_key = new_device_key
    @attacker_key = new_device_key
    @original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
  end

  teardown do
    Rails.cache = @original_cache
  end

  # C3.1: an id_token was a reusable master credential.
  test 'an id_token cannot be exchanged twice for the same audience' do
    id_token = issue_id_token

    exchange(id_token)
    assert_response :success

    exchange(id_token)
    assert_exchange_refused
  end

  # C3.1, the other half: the exchange bound the access token to whatever
  # key the caller brought, so a stolen id_token gave the thief a session
  # bound to the thief's own key.
  test 'a stolen id_token cannot be exchanged with another key than the sign-in named' do
    id_token = issue_id_token

    exchange(id_token, dpop: dpop_proof(@attacker_key))
    assert_exchange_refused 'invalid_dpop_proof'

    # ... and the attempt did not use the exchange up for the real device.
    exchange(id_token)
    assert_response :success
    assert_equal jkt_of(@device_key), decoded_access_token.first.dig('cnf', 'jkt')
  end

  test 'an id_token from a sign-in that named no device key cannot be exchanged' do
    id_token = issue_id_token(key: nil)

    exchange(id_token, dpop: dpop_proof(@attacker_key))
    assert_exchange_refused
  end

  test 'an id_token cannot be exchanged after it has expired' do
    id_token = issue_id_token

    travel Authentication::IdToken::LIFETIME + 1.second do
      exchange(id_token)
      assert_exchange_refused
    end
  end

  # C3.3: the 120-second access token was itself a valid subject token, so
  # KMS could turn the token it received into one for mainframe, and the
  # other way round.
  test 'an access token cannot be exchanged for another audience' do
    exchange(issue_id_token, audience: KMS)
    access_token = response_json['access_token']

    exchange(access_token, audience: API, dpop: dpop_proof(@attacker_key))
    assert_exchange_refused
  end

  # The same attack with the single-use record out of the way: the token
  # type alone must refuse it.
  test 'an access token is refused as subject even when a grant exists for its jti' do
    exchange(issue_id_token, audience: KMS)
    access_token = response_json['access_token']
    grant_for(decoded_access_token.first['jti'], key: @attacker_key)

    exchange(access_token, audience: API, dpop: dpop_proof(@attacker_key))
    assert_exchange_refused
  end

  test 'a token bound to a key (cnf) is refused as subject whatever its typ' do
    claims = id_token_claims(cnf: { jkt: jkt_of(@attacker_key) })
    grant_for(claims[:jti], key: @attacker_key)

    exchange(promise_signed(claims), dpop: dpop_proof(@attacker_key))
    assert_exchange_refused
  end

  test 'a token with another typ than an id_token is refused' do
    claims = id_token_claims
    grant_for(claims[:jti])

    exchange(promise_signed(claims, typ: 'dpop+jwt'))
    assert_exchange_refused
  end

  # A Promise-signed JWT that no sign-in issued: signature, claims and
  # lifetime are all fine, and it is still not an id_token.
  test 'a Promise-signed token that no sign-in issued is refused' do
    exchange(promise_signed(id_token_claims))

    assert_exchange_refused
  end

  test 'a token without exp is refused' do
    claims = id_token_claims(exp: nil)
    grant_for(claims[:jti])

    exchange(promise_signed(claims))
    assert_exchange_refused
  end

  test 'a token without jti is refused' do
    exchange(promise_signed(id_token_claims(jti: nil)))

    assert_exchange_refused
  end

  test 'a token that lives longer than an id_token is refused' do
    claims = id_token_claims(exp: Time.now.to_i + Authentication::IdToken::LIFETIME.to_i + 1)
    grant_for(claims[:jti])

    exchange(promise_signed(claims))
    assert_exchange_refused
  end

  test 'a token from another issuer is refused' do
    claims = id_token_claims(iss: 'https://api.oase.app')
    grant_for(claims[:jti])

    exchange(promise_signed(claims))
    assert_exchange_refused
  end

  test 'a token with several audiences is refused' do
    claims = id_token_claims(aud: ['example.com', 'evil.example'])
    grant_for(claims[:jti])

    exchange(promise_signed(claims))
    assert_exchange_refused
  end

  test 'a token for another relying party than the grant is refused' do
    claims = id_token_claims(aud: 'evil.example')
    grant_for(claims[:jti], relying_party_id: 'example.com')

    exchange(promise_signed(claims))
    assert_exchange_refused
  end

  test 'a token signed with an unknown key is refused' do
    claims = id_token_claims
    grant_for(claims[:jti])
    own_key = OpenSSL::PKey::EC.generate('secp521r1')
    forged = JWT.encode(claims, own_key, 'ES512', kid: Trust::Certificate.current.public_key.to_jwk['kid'])

    exchange(forged)
    assert_exchange_refused
  end

  test 'a token without kid is refused' do
    claims = id_token_claims
    grant_for(claims[:jti])

    exchange(JWT.encode(claims, Trust::Certificate.current.private_key, 'ES512'))
    assert_exchange_refused
  end

  test 'a token signed with an expired certificate is refused' do
    id_token = issue_id_token
    Trust::Certificate.update_all(expires_at: 1.minute.ago)
    Trust::Certificate.rotate!

    exchange(id_token)
    assert_exchange_refused
  end

  test 'every refusal of a subject token reads the same' do
    exchange(promise_signed(id_token_claims))
    unknown = response_json

    id_token = issue_id_token
    exchange(id_token)
    exchange(id_token)
    used = response_json

    assert_equal unknown, used
  end
end
