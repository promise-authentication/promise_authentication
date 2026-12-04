require 'test_helper'

class Authentication::RecoveryTokenTest < ActiveSupport::TestCase
  Token = Authentication::RecoveryToken

  test 'only a digest of the token is stored' do
    token = Token.issue!('u1')

    stored = Token.sole.token
    assert_match(/\A\h{64}\z/, stored)
    assert_not_equal token, stored
    assert_equal Digest::SHA256.hexdigest(token), stored
  end

  test 'the stored digest is not itself a usable token' do
    Token.issue!('u1')

    assert_nil Token.find_unexpired(Token.sole.token)
  end

  test 'a token is found until it expires' do
    token = Token.issue!('u1')

    travel Token::LIFETIME - 1.second do
      assert_equal 'u1', Token.find_unexpired(token).user_id
    end
    travel Token::LIFETIME + 1.second do
      assert_nil Token.find_unexpired(token)
    end
  end

  test 'a blank or unknown token finds nothing' do
    Token.issue!('u1')

    assert_nil Token.find_unexpired(nil)
    assert_nil Token.find_unexpired('')
    assert_nil Token.find_unexpired('nope')
  end

  test 'using up deletes every token of that user only' do
    Token.issue!('u1')
    Token.issue!('u1')
    other = Token.issue!('u2')

    Token.use_up!('u1')

    assert_equal [Token.digest(other)], Token.pluck(:token)
  end

  test 'the sweep deletes only expired tokens' do
    Token.issue!('u1')
    travel Token::LIFETIME + 1.second do
      fresh = Token.issue!('u1')

      assert_equal 1, Token.sweep_expired!
      assert_equal [Token.digest(fresh)], Token.pluck(:token)
    end
  end
end
