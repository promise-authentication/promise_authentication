# The record that an id_token was issued by a sign-in and may be exchanged
# at /oauth2/token until it expires.
#
# The exchange looks the subject token up here. A token without a row is
# refused, whatever its signature says: Promise signs several kinds of JWT
# with the same key (id_tokens, access tokens), and only this row says "this
# one came out of a sign-in".
#
# A grant exists only for a sign-in that named its device key (`dpop_jkt`,
# RFC 9449 §10), and the exchange accepts that key only. The id_token
# travels in a redirect URL (browser history, the relying party's access
# log, a Referer); bound like this, reading it there is not enough to
# exchange it. A sign-in without `dpop_jkt` leaves no row at all.
#
# Only a digest of the `jti` is stored, so the rows cannot be joined with
# the sign-in statistics (which hold the `jti`) by someone reading the
# database. Rows are deleted once expired: every new grant sweeps.
class Oauth2::IdTokenGrant < ApplicationRecord
  # Keeps the thumbprint out of #inspect, and with it out of logs and
  # error reports that print a record.
  self.filter_attributes = [:dpop_jkt]

  scope :unexpired, -> { where('expires_at > ?', Time.current) }
  scope :expired, -> { where('expires_at <= ?', Time.current) }

  def self.digest(jti) = Digest::SHA256.hexdigest(jti.to_s)

  # An RFC 7638 SHA-256 thumbprint: 32 bytes, base64url without padding.
  JKT_FORMAT = /\A[A-Za-z0-9_-]{43}\z/

  # Returns nil (and records nothing) for a sign-in that named no device
  # key, or something that is not a thumbprint.
  def self.record!(id_token, dpop_jkt:)
    return unless dpop_jkt.is_a?(String) && dpop_jkt.match?(JKT_FORMAT)

    sweep_expired!
    create!(
      jti_digest: digest(id_token.jti),
      relying_party_id: id_token.aud,
      dpop_jkt: dpop_jkt,
      expires_at: Authentication::IdToken::LIFETIME.from_now
    )
  end

  def self.find_unexpired(jti)
    return if jti.blank?

    unexpired.find_by(jti_digest: digest(jti))
  end

  def bound_to?(jkt)
    ActiveSupport::SecurityUtils.secure_compare(dpop_jkt, jkt.to_s)
  end

  def self.sweep_expired!
    expired.delete_all
  end
end
