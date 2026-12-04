require 'test_helper'

class Dpop::ProofTest < ActiveSupport::TestCase
  HTM = 'POST'.freeze
  HTU = 'https://promise.example/oauth2/token'.freeze

  setup do
    @key = OpenSSL::PKey::EC.generate('prime256v1')
    @jwk = JSON::JWK.new(@key).as_json.slice('kty', 'crv', 'x', 'y')
  end

  test 'verifies a well-formed proof and exposes jkt + jti' do
    jti = SecureRandom.uuid
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: jti })

    proof = Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)

    assert_equal jti, proof.jti
    assert_equal JSON::JWK.new(@key).thumbprint, proof.jkt
  end

  test 'rejects a missing header' do
    error = assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(nil, http_method: HTM, http_url: HTU)
    end
    assert_match(/missing/i, error.message)
  end

  test 'rejects wrong typ' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid }, typ: 'jwt')

    assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
  end

  test 'rejects wrong htm' do
    token = sign_proof(payload: { htm: 'GET', htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid })

    error = assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
    assert_match(/htm/, error.message)
  end

  test 'rejects wrong htu' do
    token = sign_proof(payload: { htm: HTM, htu: 'https://elsewhere.example/oauth2/token', iat: Time.now.to_i, jti: SecureRandom.uuid })

    error = assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
    assert_match(/htu/, error.message)
  end

  test 'tolerates htu with query/fragment' do
    token = sign_proof(payload: { htm: HTM, htu: "#{HTU}?foo=bar#frag", iat: Time.now.to_i, jti: SecureRandom.uuid })

    assert_nothing_raised do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: "#{HTU}?baz=1")
    end
  end

  test 'rejects iat too far in the past' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i - 600, jti: SecureRandom.uuid })

    assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
  end

  test 'rejects iat too far in the future' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i + 600, jti: SecureRandom.uuid })

    assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
  end

  test 'rejects missing jti' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i })

    assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
  end

  test 'verifying alone does not use the proof up' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid })

    Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)

    assert_nothing_raised { Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU) }
    assert_equal 0, Oauth2::SingleUse.count
  end

  test 'a proof can be claimed once' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid })

    Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU).claim!

    error = assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU).claim!
    end
    assert_match(/replayed/, error.message)
  end

  test 'the claim lasts as long as the proof could be accepted, in the shared store' do
    jti = SecureRandom.uuid
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i + 60, jti: jti })

    freeze_time do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU).claim!

      claim = Oauth2::SingleUse.find_by!(key_digest: Oauth2::SingleUse.digest("dpop-proof:#{jti}"))
      assert_equal 120.seconds.from_now, claim.expires_at
    end
  end

  test 'rejects a jti that is not a string' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: 12_345 })

    assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
  end

  test 'rejects a missing or non-integer iat' do
    [nil, 1.5].each do |iat|
      token = sign_proof(payload: { htm: HTM, htu: HTU, iat: iat, jti: SecureRandom.uuid }.compact)

      error = assert_raises(Dpop::Proof::InvalidProof) do
        Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
      end
      assert_match(/iat/, error.message)
    end
  end

  test 'accepts any of several urls, and nothing else' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid })

    assert_nothing_raised do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: ['https://other.example/oauth2/token', HTU])
    end
    assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: ['https://other.example/oauth2/token'])
    end
  end

  test 'rejects an htu that is missing or not a URL' do
    [nil, 'https://bad host/oauth2/token'].each do |htu|
      token = sign_proof(payload: { htm: HTM, htu: htu, iat: Time.now.to_i, jti: SecureRandom.uuid }.compact)

      error = assert_raises(Dpop::Proof::InvalidProof) do
        Dpop::Proof.verify!(token, http_method: HTM, http_url: [HTU, nil, 'https://bad host/oauth2/token'])
      end
      assert_match(/htu/, error.message)
    end
  end

  # RFC 9449 §4.3, check 7: the header carries a public key only.
  test 'rejects a jwk that carries the private key' do
    private_jwk = @jwk.merge('d' => Base64.urlsafe_encode64(@key.private_key.to_s(2), padding: false))
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid }, jwk: private_jwk)

    error = assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
    assert_match(/private key/, error.message)
  end

  test 'rejects a symmetric key' do
    secret = SecureRandom.random_bytes(32)
    jwk = { 'kty' => 'oct', 'k' => Base64.urlsafe_encode64(secret, padding: false) }
    payload = { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid }

    %w[HS256 ES256].each do |alg|
      token = JWT.encode(payload, alg == 'HS256' ? secret : @key, alg, typ: 'dpop+jwt', jwk: jwk)

      assert_raises(Dpop::Proof::InvalidProof) do
        Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
      end
    end
  end

  test 'rejects alg none and a proof without jwk' do
    payload = { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid }

    assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(JWT.encode(payload, nil, 'none', typ: 'dpop+jwt', jwk: @jwk), http_method: HTM, http_url: HTU)
    end
    error = assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(JWT.encode(payload, @key, 'ES256', typ: 'dpop+jwt'), http_method: HTM, http_url: HTU)
    end
    assert_match(/missing jwk/, error.message)
  end

  test 'a jwk the key library cannot read is an invalid proof, not a crash' do
    payload = { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid }

    [@jwk.merge('crv' => 'P-999'), @jwk.except('x'), @jwk.merge('x' => 'AAAA', 'y' => 'AAAA'), { 'kty' => 'RSA' }].each do |jwk|
      token = sign_proof(payload: payload, jwk: jwk)

      assert_raises(Dpop::Proof::InvalidProof, jwk.inspect) do
        Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
      end
    end
  end

  test 'rejects something that is not a JWT' do
    error = assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!('one-proof, another-proof', http_method: HTM, http_url: HTU)
    end
    assert_match(/malformed/, error.message)
  end

  test 'rejects signature signed by a different key' do
    forged_key = OpenSSL::PKey::EC.generate('prime256v1')
    payload = { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid }
    # JWK header claims our key, but token is signed by forged_key
    token = JWT.encode(payload, forged_key, 'ES256', typ: 'dpop+jwt', jwk: @jwk)

    assert_raises(Dpop::Proof::InvalidProof) do
      Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    end
  end

  test 'jkt matches RFC 7638 thumbprint of embedded jwk' do
    token = sign_proof(payload: { htm: HTM, htu: HTU, iat: Time.now.to_i, jti: SecureRandom.uuid })

    proof = Dpop::Proof.verify!(token, http_method: HTM, http_url: HTU)
    assert_equal JSON::JWK.new(@key).thumbprint, proof.jkt
  end

  private

  def sign_proof(payload:, typ: 'dpop+jwt', alg: 'ES256', jwk: @jwk, key: @key)
    JWT.encode(payload, key, alg, typ: typ, jwk: jwk)
  end
end
