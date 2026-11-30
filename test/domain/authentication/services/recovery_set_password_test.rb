require 'test_helper'

class Authentication::Services::RecoverySetPasswordTest < ActiveSupport::TestCase
  test 'refuses an expired token' do
    token = Authentication::RecoveryToken.issue!('u1')

    travel Authentication::RecoveryToken::LIFETIME + 1.second do
      error = assert_raises(ActiveRecord::RecordNotFound) do
        Authentication::Services::RecoverySetPassword.new(token: token, new_password: 'x').call!
      end
      assert_equal 'recovery token is unknown or expired', error.message
    end
  end
end
