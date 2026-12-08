# The subject token of a token exchange: an id_token Promise issued at a
# sign-in, and nothing else.
#
# "Signed by Promise" is not enough. Promise signs id_tokens and access
# tokens with the same key, so every check that tells them apart is made
# here: the token type, the claims an id_token must have, its lifetime, and
# that it is not bound to a key (`cnf`), which only access tokens are.
# Whether this id_token may be exchanged (and how often) is decided by
# Oauth2::IdTokenGrant, not here.
class Oauth2::SubjectToken
  class Invalid < StandardError; end

  ALGORITHM = 'ES512'.freeze
  REQUIRED_CLAIMS = %w[iss sub aud iat exp jti].freeze
  # An id_token carries no `typ`; "JWT" is the generic value a library may
  # add. Anything else (`at+jwt`, `dpop+jwt`) is another kind of token.
  ID_TOKEN_TYPES = [nil, 'JWT'].freeze

  attr_reader :sub, :aud, :jti

  def self.verify!(string)
    new(string).tap(&:verify!)
  end

  def initialize(string)
    @string = string.to_s
  end

  def verify!
    header = unverified_header
    raise Invalid, 'not an id_token' unless ID_TOKEN_TYPES.include?(header['typ'])

    payload = decode!(signing_key!(header['kid']))
    raise Invalid, 'bound to a key' if payload.key?('cnf')
    raise Invalid, 'malformed claims' unless %w[sub aud jti].all? { |claim| payload[claim].is_a?(String) && payload[claim].present? }
    raise Invalid, 'lifetime too long' unless lifetime_within_limit?(payload)

    @sub = payload['sub']
    @aud = payload['aud']
    @jti = payload['jti']
    self
  end

  private

  def unverified_header
    _payload, header = JWT.decode(@string, nil, false)
    header
  rescue JWT::DecodeError
    raise Invalid, 'malformed'
  end

  # Any certificate that has not expired, found by `kid`: the same set the
  # JWKS publishes, so an id_token issued just before a rotation still
  # verifies here, as it does at a relying party.
  def signing_key!(kid)
    key = Trust::Certificate.unexpired.map(&:public_key).find { |candidate| candidate.to_jwk['kid'] == kid }
    key || raise(Invalid, 'unknown signing key')
  end

  def decode!(key)
    payload, _header = JWT.decode(
      @string, key, true,
      algorithm: ALGORITHM,
      required_claims: REQUIRED_CLAIMS,
      iss: Authentication::IdToken.issuer,
      verify_iss: true
    )
    payload
  rescue JWT::DecodeError
    # Also JWT::ExpiredSignature, JWT::VerificationError, JWT::InvalidIssuerError
    # and JWT::MissingRequiredClaim: all are DecodeErrors.
    raise Invalid, 'not valid'
  end

  # A token that lives longer than an id_token does was not issued as one.
  def lifetime_within_limit?(payload)
    payload['exp'].to_i - payload['iat'].to_i <= Authentication::IdToken::LIFETIME.to_i
  end
end
