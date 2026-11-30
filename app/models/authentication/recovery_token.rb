class Authentication::RecoveryToken < ApplicationRecord
  # How long the link in a recovery mail works. Long enough to find the mail,
  # short enough that an old mail in a compromised mailbox can't be used to
  # take over the account months later.
  LIFETIME = 24.hours

  scope :unexpired, -> { where('created_at > ?', LIFETIME.ago) }
  scope :expired, -> { where('created_at <= ?', LIFETIME.ago) }

  # Only a digest of the token is stored, so someone who can read the
  # database can't use the rows as recovery links. The token is random
  # (a UUID), so a plain SHA-256 is enough; no salt or slow hash needed.
  def self.digest(token) = Digest::SHA256.hexdigest(token.to_s)

  # A new recovery token for the user. Returns the token itself, which only
  # ever exists in the recovery mail.
  def self.issue!(user_id)
    token = SecureRandom.uuid
    create!(user_id: user_id, token: digest(token))
    token
  end

  def self.find_unexpired(token)
    return if token.blank?

    unexpired.find_by(token: digest(token))
  end

  # Once a user has recovered, none of their other recovery mails may work.
  def self.use_up!(user_id)
    where(user_id: user_id).delete_all
  end

  def self.sweep_expired!
    expired.delete_all
  end
end
