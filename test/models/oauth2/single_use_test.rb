require 'test_helper'

class Oauth2::SingleUseTest < ActiveSupport::TestCase
  test 'a key can be claimed once' do
    assert Oauth2::SingleUse.claim!('a', expires_at: 1.minute.from_now)
    assert_not Oauth2::SingleUse.claim!('a', expires_at: 1.minute.from_now)
    assert Oauth2::SingleUse.claim!('b', expires_at: 1.minute.from_now)
  end

  test 'stores a digest, never the key' do
    Oauth2::SingleUse.claim!('a', expires_at: 1.minute.from_now)

    assert_equal [Digest::SHA256.hexdigest('a')], Oauth2::SingleUse.pluck(:key_digest)
  end

  test 'a refused claim leaves the surrounding transaction usable' do
    Oauth2::SingleUse.claim!('a', expires_at: 1.minute.from_now)

    Oauth2::SingleUse.transaction do
      assert_not Oauth2::SingleUse.claim!('a', expires_at: 1.minute.from_now)
      assert Oauth2::SingleUse.claim!('c', expires_at: 1.minute.from_now)
    end
    assert_equal 2, Oauth2::SingleUse.count
  end

  test 'expired claims are swept and the key is free again' do
    Oauth2::SingleUse.claim!('a', expires_at: 1.minute.from_now)

    travel 2.minutes do
      assert Oauth2::SingleUse.claim!('a', expires_at: 1.minute.from_now)
      assert_equal 1, Oauth2::SingleUse.count
    end
  end

  test 'fails closed when the store is unavailable' do
    Oauth2::SingleUse.stub :create!, ->(*) { raise ActiveRecord::StatementInvalid, 'no such table' } do
      assert_raises(ActiveRecord::StatementInvalid) { Oauth2::SingleUse.claim!('a', expires_at: 1.minute.from_now) }
    end
  end
end
