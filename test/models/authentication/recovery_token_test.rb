require 'test_helper'

class Authentication::RecoveryTokenTest < ActiveSupport::TestCase
  Token = Authentication::RecoveryToken

  test 'a token is found until it expires' do
    Token.create!(token: 'abc', user_id: 'u1')

    travel Token::LIFETIME - 1.second do
      assert_equal 'u1', Token.find_unexpired('abc').user_id
    end
    travel Token::LIFETIME + 1.second do
      assert_nil Token.find_unexpired('abc')
    end
  end

  test 'a blank or unknown token finds nothing' do
    Token.create!(token: 'abc', user_id: 'u1')

    assert_nil Token.find_unexpired(nil)
    assert_nil Token.find_unexpired('')
    assert_nil Token.find_unexpired('nope')
  end

  test 'using up deletes every token of that user only' do
    Token.create!(token: 'a', user_id: 'u1')
    Token.create!(token: 'b', user_id: 'u1')
    Token.create!(token: 'c', user_id: 'u2')

    Token.use_up!('u1')

    assert_equal %w[c], Token.pluck(:token)
  end

  test 'the sweep deletes only expired tokens' do
    Token.create!(token: 'old', user_id: 'u1')
    travel Token::LIFETIME + 1.second do
      Token.create!(token: 'new', user_id: 'u1')

      assert_equal 1, Token.sweep_expired!
      assert_equal %w[new], Token.pluck(:token)
    end
  end
end
