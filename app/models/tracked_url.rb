# What visit statistics may keep of a URL (Ahoy's landing_page and
# referrer). Our own links carry secrets: recovery links have the token in
# the path (/tokens/<token>/recoveries), magic links and e-mail
# verification put the token, the e-mail address and the code in the query.
# /privacy promises statistics never hold an e-mail address, and a stored
# token is a live way into an account until it expires.
#
# So only the scheme, host and path are kept, with secret-looking path
# segments replaced; of another site's URL only its origin. Unparsable or
# non-web URLs are dropped.
module TrackedUrl
  MASK = ':secret'

  # Opaque ids: UUIDs, hex and base64 tokens. Long and with a digit, which
  # our readable segments (/a/oase.app, /registrations/verify_email) lack.
  SECRET_SEGMENT = /\A(?=[^\/]*\d)[A-Za-z0-9_.~%-]{20,}\z/

  # Anything with an @, raw or percent-encoded: people type their e-mail
  # address where a party's domain goes (/admin/relying_parties/<id>).
  EMAIL_SEGMENT = /@|%40/i

  def self.scrub(url, own_host:)
    return nil if url.blank?

    uri = URI.parse(url)
    return nil unless %w[http https].include?(uri.scheme) && uri.host.present?

    origin = "#{uri.scheme}://#{uri.host}#{":#{uri.port}" unless uri.port == uri.default_port}"
    return origin unless uri.host.casecmp?(own_host.to_s)

    origin + scrub_path(uri.path)
  rescue URI::InvalidURIError
    nil
  end

  def self.scrub_path(path)
    segments = path.split('/', -1)
    segments.each_with_index.map do |segment, i|
      after_tokens = i.positive? && segments[i - 1] == 'tokens' && segment.present?
      after_tokens || segment.match?(SECRET_SEGMENT) || segment.match?(EMAIL_SEGMENT) ? MASK : segment
    end.join('/')
  end
end
