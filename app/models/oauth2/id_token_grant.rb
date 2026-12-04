# The record that an id_token was issued by a sign-in and may be exchanged
# at /oauth2/token until it expires.
#
# The exchange looks the subject token up here. A token without a row is
# refused, whatever its signature says: Promise signs several kinds of JWT
# with the same key (id_tokens, access tokens), and only this row says "this
# one came out of a sign-in".
#
# Only a digest of the `jti` is stored, so the rows cannot be joined with
# the sign-in statistics (which hold the `jti`) by someone reading the
# database. Rows are deleted once expired: every new grant sweeps.
class Oauth2::IdTokenGrant < ApplicationRecord
  scope :unexpired, -> { where('expires_at > ?', Time.current) }
  scope :expired, -> { where('expires_at <= ?', Time.current) }

  def self.digest(jti) = Digest::SHA256.hexdigest(jti.to_s)

  def self.record!(id_token)
    sweep_expired!
    create!(
      jti_digest: digest(id_token.jti),
      relying_party_id: id_token.aud,
      expires_at: Authentication::IdToken::LIFETIME.from_now
    )
  end

  def self.find_unexpired(jti)
    return if jti.blank?

    unexpired.find_by(jti_digest: digest(jti))
  end

  def self.sweep_expired!
    expired.delete_all
  end
end
