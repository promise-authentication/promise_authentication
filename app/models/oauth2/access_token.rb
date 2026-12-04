# The access token a token exchange hands out: short-lived, for one
# audience, bound to the caller's DPoP key (`cnf.jkt`, RFC 9449 §6.1).
#
# The `typ` header (`at+jwt`, RFC 9068) says what it is, so a resource
# server (and Promise's own exchange) can tell it from an id_token although
# both are signed with the same key.
module Oauth2::AccessToken
  TYP = 'at+jwt'.freeze
  TTL = 120

  module_function

  def issue(sub:, audience:, jkt:, client_id:)
    cert = Trust::Certificate.current
    now = Time.now.to_i

    payload = {
      iss: Authentication::IdToken.issuer,
      sub: sub,
      aud: audience,
      client_id: client_id,
      iat: now,
      exp: now + TTL,
      jti: SecureRandom.uuid,
      cnf: { jkt: jkt }
    }

    JWT.encode(payload, cert.private_key, 'ES512', kid: cert.public_key.to_jwk['kid'], typ: TYP)
  end
end
