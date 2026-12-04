require 'json/jwt'

module Dpop
  # A DPoP proof (RFC 9449 §4): a JWT the client signs with its device key
  # for one request. `verify!` checks the proof; `claim!` then uses its
  # `jti` up, so the same proof cannot be sent again.
  class Proof
    class InvalidProof < StandardError; end

    TYP = 'dpop+jwt'.freeze
    SUPPORTED_ALGS = %w[ES256 ES384 ES512 RS256 PS256].freeze
    KEY_TYPES = %w[EC RSA].freeze
    # A proof carries the public key. One that also carries private key
    # material (RFC 9449 §4.3, check 7) is refused.
    PRIVATE_JWK_MEMBERS = %w[d p q dp dq qi oth k].freeze
    DEFAULT_SKEW = 60
    # As long as a proof can be accepted: `iat` may be DEFAULT_SKEW old and
    # DEFAULT_SKEW ahead.
    JTI_TTL = 120

    attr_reader :jkt, :jti

    # http_url: the URL the proof must name in `htu`, or several accepted ones.
    def self.verify!(header_value, http_method:, http_url:, clock_skew: DEFAULT_SKEW, now: Time.now)
      raise InvalidProof, 'missing DPoP header' if header_value.blank?

      new(header_value, http_method: http_method, http_url: http_url, clock_skew: clock_skew, now: now).tap(&:verify!)
    end

    def initialize(token, http_method:, http_url:, clock_skew:, now:)
      @token = token
      @http_method = http_method.to_s.upcase
      @http_urls = Array(http_url).map { |url| canonical_url(url) }
      @clock_skew = clock_skew
      @now = now
    end

    def verify!
      header, payload = decode_and_verify_signature!
      verify_header!(header)
      verify_payload!(payload)
      @jti = payload['jti']
      @jkt = JSON::JWK.new(header['jwk']).thumbprint
      self
    end

    # Uses the proof up. Kept apart from `verify!` so the caller can claim
    # last, once it knows who is asking: the record is a database row
    # (Oauth2::SingleUse: shared by all dynos, atomic, fails closed), and
    # nobody should be able to write rows by sending self-signed proofs.
    def claim!
      return if Oauth2::SingleUse.claim!("dpop-proof:#{@jti}", expires_at: JTI_TTL.seconds.from_now)

      raise InvalidProof, 'jti replayed'
    end

    private

    def decode_and_verify_signature!
      header = unverified_header
      raise InvalidProof, 'unsupported alg' unless SUPPORTED_ALGS.include?(header['alg'])

      payload, verified_header = JWT.decode(@token, public_key!(header['jwk']), true, algorithm: header['alg'])
      [verified_header, payload]
    rescue InvalidProof
      raise
    rescue StandardError => e
      # Whatever a hostile `jwk` or signature makes the libraries raise is
      # an invalid proof, never a 500.
      raise InvalidProof, "signature invalid: #{e.class}"
    end

    def public_key!(jwk)
      raise InvalidProof, 'missing jwk in header' unless jwk.is_a?(Hash)
      raise InvalidProof, 'unsupported key type' unless KEY_TYPES.include?(jwk['kty'])
      raise InvalidProof, 'private key in jwk' if jwk.keys.intersect?(PRIVATE_JWK_MEMBERS)

      JSON::JWK.new(jwk).to_key
    end

    def unverified_header
      _payload, header = JWT.decode(@token, nil, false)
      header
    rescue JWT::DecodeError => e
      raise InvalidProof, "malformed proof: #{e.class}"
    end

    def verify_header!(header)
      raise InvalidProof, 'wrong typ' unless header['typ'] == TYP
    end

    def verify_payload!(payload)
      raise InvalidProof, 'wrong htm' unless payload['htm'].to_s.upcase == @http_method

      htu = canonical_url(payload['htu'])
      raise InvalidProof, 'wrong htu' unless htu && @http_urls.include?(htu)
      raise InvalidProof, 'missing jti' unless payload['jti'].is_a?(String) && payload['jti'].present?

      iat = payload['iat']
      raise InvalidProof, 'missing iat' unless iat.is_a?(Integer)

      now_i = @now.to_i
      raise InvalidProof, 'iat too far in past' if iat < now_i - @clock_skew
      raise InvalidProof, 'iat too far in future' if iat > now_i + @clock_skew
    end

    # Without query and fragment (RFC 9449 §4.3, check 9).
    def canonical_url(url)
      return nil if url.blank?

      uri = URI.parse(url.to_s)
      uri.fragment = nil
      uri.query = nil
      uri.to_s
    rescue URI::InvalidURIError
      nil
    end
  end
end
