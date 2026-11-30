require 'test_helper'

class Authentication::Services::RecoverySetPasswordTest < ActiveSupport::TestCase
  test 'refuses an expired token' do
    Authentication::RecoveryToken.create!(token: 'abc', user_id: 'u1')

    travel Authentication::RecoveryToken::LIFETIME + 1.second do
      error = assert_raises(ActiveRecord::RecordNotFound) do
        Authentication::Services::RecoverySetPassword.new(token: 'abc', new_password: 'x').call!
      end
      assert_equal 'recovery token is unknown or expired', error.message
    end
  end
end
