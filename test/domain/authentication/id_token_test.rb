require 'test_helper'

class Authentication::IdTokenTest < ActiveSupport::TestCase
  setup do
    Trust::Certificate.rotate!
  end

  test 'encode' do
    token = Authentication::IdToken.new(
      sub: 'hello',
      nonce: 'nonce'
    )

    id_token = token.to_s

    new_token = Authentication::IdToken.parse(id_token)

    assert_equal new_token.sub, 'hello'
    assert_equal new_token.nonce, 'nonce'
  end

  test 'is issued by production unless PROMISE_HOST says otherwise' do
    assert_equal 'https://promiseauthentication.org', Authentication::IdToken.new(sub: 'hello').payload[:iss]
  end

  test 'is issued by the configured host, so staging tokens point at staging keys' do
    original = Rails.configuration.x.promise_host
    Rails.configuration.x.promise_host = 'beta.promiseauthentication.org'

    assert_equal 'https://beta.promiseauthentication.org', Authentication::IdToken.new(sub: 'hello').payload[:iss]
  ensure
    Rails.configuration.x.promise_host = original
  end

  test 'expires a fixed lifetime after it was issued' do
    freeze_time do
      payload = Authentication::IdToken.new(sub: 'hello').payload

      assert_equal Time.now.to_i, payload[:iat]
      assert_equal (Time.now + Authentication::IdToken::LIFETIME).to_i, payload[:exp]
    end
  end

  test 'is accepted until it expires' do
    id_token = Authentication::IdToken.new(sub: 'hello').to_s

    travel Authentication::IdToken::LIFETIME - 1.second do
      assert_equal 'hello', Authentication::IdToken.parse(id_token).sub
    end
  end

  test 'is rejected once it has expired' do
    id_token = Authentication::IdToken.new(sub: 'hello').to_s

    travel Authentication::IdToken::LIFETIME + 1.second do
      assert_raises(JWT::ExpiredSignature) { Authentication::IdToken.parse(id_token) }
    end
  end

  test 'is rejected when signed with another key' do
    other_key = OpenSSL::PKey::EC.generate 'secp521r1'
    forged = JWT.encode(Authentication::IdToken.new(sub: 'hello').payload, other_key, 'ES512')

    assert_raises(JWT::VerificationError) { Authentication::IdToken.parse(forged) }
  end

  test 'is rejected when it is unsigned' do
    unsigned = JWT.encode(Authentication::IdToken.new(sub: 'hello').payload, nil, 'none')

    assert_raises(JWT::IncorrectAlgorithm) { Authentication::IdToken.parse(unsigned) }
  end
end
