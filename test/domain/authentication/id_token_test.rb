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
end
