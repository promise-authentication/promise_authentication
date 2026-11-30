# Recovery tokens are stored as SHA-256 digests from now on. Hash the rows
# that still hold a token in plain text, so links already mailed keep working.
class HashRecoveryTokens < ActiveRecord::Migration[8.0]
  class RecoveryToken < ActiveRecord::Base
    self.table_name = 'authentication_recovery_tokens'
  end

  def up
    RecoveryToken.find_each do |row|
      next if row.token.to_s.match?(/\A\h{64}\z/) # already a digest

      row.update_columns(token: Digest::SHA256.hexdigest(row.token.to_s))
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
