# Shared by the tests of the token exchange (/oauth2/token).
module Oauth2TestHelper
  GRANT_TYPE = 'urn:ietf:params:oauth:grant-type:token-exchange'.freeze
  ID_TOKEN_TYPE = 'urn:ietf:params:oauth:token-type:id_token'.freeze
  ACCESS_TOKEN_TYPE = 'urn:ietf:params:oauth:token-type:access_token'.freeze
  TOKEN_URL = 'http://www.example.com/oauth2/token'.freeze
  ISSUER = 'https://promiseauthentication.org'.freeze
  API = 'https://api.example.com'.freeze
  KMS = 'https://kms.example.com'.freeze

  # What the relying party publishes at /.well-known/promise.json.
  def stub_relying_party(id = 'example.com', resource_audiences: [API, KMS], **config)
    stub_request(:get, "https://#{id}/.well-known/promise.json")
      .to_return(status: 200, body: config.merge(resource_audiences: resource_audiences).compact.to_json)
  end

  def new_device_key
    OpenSSL::PKey::EC.generate('prime256v1')
  end

  def public_jwk(key)
    JSON::JWK.new(key).as_json.slice('kty', 'crv', 'x', 'y')
  end

  def jkt_of(key)
    JSON::JWK.new(key).thumbprint
  end

  # An id_token as a sign-in issues it: the token plus the record that it
  # may be exchanged (what AuthenticationController#go_to does).
  def issue_id_token(sub: 'user-abc', aud: 'example.com', jti: SecureRandom.uuid, key: @device_key)
    id_token = Authentication::IdToken.new(sub: sub, aud: aud, jti: jti)
    Oauth2::IdTokenGrant.record!(id_token, dpop_jkt: key && jkt_of(key))
    id_token.to_s
  end

  # Any JWT signed with Promise's current key: what an attacker holds who
  # got hold of some Promise-signed token, or what a bug could mint.
  def promise_signed(payload, header = {})
    cert = Trust::Certificate.current
    JWT.encode(payload, cert.private_key, 'ES512', { kid: cert.public_key.to_jwk['kid'] }.merge(header))
  end

  def id_token_claims(overrides = {})
    now = Time.now.to_i
    { iss: ISSUER, sub: 'user-abc', aud: 'example.com', iat: now, exp: now + 600, jti: SecureRandom.uuid }
      .merge(overrides).compact
  end

  def grant_for(jti, relying_party_id: 'example.com', key: @device_key)
    Oauth2::IdTokenGrant.create!(
      jti_digest: Oauth2::IdTokenGrant.digest(jti),
      relying_party_id: relying_party_id,
      dpop_jkt: jkt_of(key),
      expires_at: 10.minutes.from_now
    )
  end

  def dpop_proof(key = @device_key, htm: 'POST', htu: TOKEN_URL, iat: Time.now.to_i, jti: SecureRandom.uuid, jwk: nil)
    JWT.encode(
      { htm: htm, htu: htu, iat: iat, jti: jti },
      key,
      'ES256',
      typ: 'dpop+jwt',
      jwk: jwk || public_jwk(key)
    )
  end

  def exchange(subject_token, audience: API, dpop: dpop_proof, **overrides)
    params = {
      grant_type: GRANT_TYPE,
      subject_token: subject_token,
      subject_token_type: ID_TOKEN_TYPE,
      audience: audience
    }.merge(overrides).compact

    headers = {}
    headers['DPoP'] = dpop if dpop

    post '/oauth2/token', params: params, headers: headers
  end

  def response_json
    JSON.parse(response.body)
  end

  def assert_exchange_refused(error = 'invalid_grant', status: :bad_request)
    assert_response status
    assert_equal error, response_json['error']
    assert_nil response_json['access_token']
  end

  def decoded_access_token
    JWT.decode(response_json['access_token'], Trust::Certificate.current.public_key, true, { algorithm: 'ES512' })
  end
end
