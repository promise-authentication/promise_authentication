require 'test_helper'

class Trust::KeyPairTest < ActiveSupport::TestCase
  test 'sends the registry secret as a bearer token' do
    assert_equal 'Bearer registry-secret', Trust::KeyPair.headers['Authorization']
  end

  test 'sends no Authorization header without a secret (legacy path form)' do
    ENV['PROMISE_KEY_REGISTRY_API_SECRET'] = nil

    assert_nil Trust::KeyPair.headers['Authorization']
  end

  test 'the secret is not part of the URL' do
    assert_equal '/key_pairs/abc.json', Trust::KeyPair.element_path('abc')
  end
end
