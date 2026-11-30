require 'test_helper'
require Rails.root.join('db/migrate/20261130140000_hash_recovery_tokens')

class HashRecoveryTokensMigrationTest < ActiveSupport::TestCase
  test 'hashes plain-text tokens once, so links already mailed keep working' do
    plain = SecureRandom.uuid
    Authentication::RecoveryToken.create!(user_id: 'u1', token: plain)
    already = Authentication::RecoveryToken.issue!('u2')

    migration = HashRecoveryTokens.new
    migration.verbose = false
    2.times { migration.up }

    assert_equal 'u1', Authentication::RecoveryToken.find_unexpired(plain).user_id
    assert_equal 'u2', Authentication::RecoveryToken.find_unexpired(already).user_id
  end
end
