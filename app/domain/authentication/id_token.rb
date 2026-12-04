class Authentication::IdToken
  include ActiveModel::Model

  # A relying party exchanges the token right after the redirect. Ten minutes
  # leaves room for a slow "Open in app?" prompt, while a token that leaks
  # (logs, browser history, referer) soon stops being usable.
  LIFETIME = 10.minutes

  attr_accessor :sub, :aud, :iat, :exp, :iss, :nonce, :jti

  def self.current
    Trust::Certificate.current
  end

  def self.issuer
    ENV.fetch('PROMISE_ISSUER', 'https://promiseauthentication.org')
  end

  def to_s
    cert = self.class.current
    jwk = cert.public_key.to_jwk
    kid = jwk["kid"]
    JWT.encode(payload, self.class.current.private_key, 'ES512', kid: kid).encode('utf-8')
  end

  # Rejects expired tokens (JWT::ExpiredSignature): the jwt gem checks exp.
  def self.parse(string)
    decoded_token = JWT.decode string, current.public_key, true, { algorithm: 'ES512' }
    self.new(decoded_token.first)
  end

  def payload
    issued_at = (iat || Time.now).to_i

    {
      jti: jti,
      sub: sub,
      aud: aud,
      iss: self.class.issuer,
      iat: issued_at,
      exp: issued_at + LIFETIME.to_i,
      nonce: nonce
    }.compact
  end
end
