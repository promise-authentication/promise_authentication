# Something that may happen once. `claim!` answers true the first time a
# key is seen and false every time after, until the claim has expired.
#
# Backed by a unique index, so two requests on two dynos cannot both win;
# a missing table or a database error raises instead of letting the request
# through. Only a digest of the key is stored.
class Oauth2::SingleUse < ApplicationRecord
  scope :expired, -> { where('expires_at <= ?', Time.current) }

  def self.digest(key) = Digest::SHA256.hexdigest(key.to_s)

  def self.claim!(key, expires_at:)
    sweep_expired!
    # Its own (nested) transaction: a refused insert must not poison a
    # transaction the caller may have open.
    transaction(requires_new: true) do
      create!(key_digest: digest(key), expires_at: expires_at)
    end
    true
  rescue ActiveRecord::RecordNotUnique
    false
  end

  def self.sweep_expired!
    expired.delete_all
  end
end
