require 'test_helper'

class Oauth2::IdTokenGrantTest < ActiveSupport::TestCase
  def id_token(jti = SecureRandom.uuid)
    Authentication::IdToken.new(sub: 'user', aud: 'example.com', jti: jti)
  end

  test 'records a grant that lasts as long as the id_token' do
    freeze_time do
      grant = Oauth2::IdTokenGrant.record!(id_token)

      assert_equal 'example.com', grant.relying_party_id
      assert_equal Authentication::IdToken::LIFETIME.from_now, grant.expires_at
    end
  end

  test 'stores a digest, never the jti' do
    grant = Oauth2::IdTokenGrant.record!(id_token('the-jti'))

    assert_equal Digest::SHA256.hexdigest('the-jti'), grant.jti_digest
    assert_not_includes grant.attributes.values, 'the-jti'
  end

  test 'finds a grant by jti until it expires' do
    Oauth2::IdTokenGrant.record!(id_token('the-jti'))

    assert Oauth2::IdTokenGrant.find_unexpired('the-jti')
    assert_nil Oauth2::IdTokenGrant.find_unexpired('another-jti')
    assert_nil Oauth2::IdTokenGrant.find_unexpired(nil)

    travel Authentication::IdToken::LIFETIME + 1.second do
      assert_nil Oauth2::IdTokenGrant.find_unexpired('the-jti')
    end
  end

  test 'a new grant sweeps the expired ones' do
    Oauth2::IdTokenGrant.record!(id_token('old'))

    travel Authentication::IdToken::LIFETIME + 1.second do
      Oauth2::IdTokenGrant.record!(id_token('new'))

      assert_equal [Oauth2::IdTokenGrant.digest('new')], Oauth2::IdTokenGrant.pluck(:jti_digest)
    end
  end
end
