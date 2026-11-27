class Authentication::RecoveryToken < ApplicationRecord
  # How long the link in a recovery mail works. Long enough to find the mail,
  # short enough that an old mail in a compromised mailbox can't be used to
  # take over the account months later.
  LIFETIME = 24.hours

  scope :unexpired, -> { where('created_at > ?', LIFETIME.ago) }
  scope :expired, -> { where('created_at <= ?', LIFETIME.ago) }

  def self.find_unexpired(token)
    return if token.blank?

    unexpired.find_by(token: token)
  end

  # Once a user has recovered, none of their other recovery mails may work.
  def self.use_up!(user_id)
    where(user_id: user_id).delete_all
  end

  def self.sweep_expired!
    expired.delete_all
  end
end
