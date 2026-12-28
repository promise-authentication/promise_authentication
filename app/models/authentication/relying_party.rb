class Authentication::RelyingParty
  class InvalidRedirectUri < Exception; end
  # The party's well-known config couldn't be fetched (site down, network
  # blip) and no last-good copy was cached — the redirect_uri may well be
  # legitimate, we just can't verify it right now. Distinct from
  # InvalidRedirectUri, which means the uri was checked and rejected.
  class WellKnownUnavailable < StandardError; end

  include ActiveModel::Model

  attr_accessor :id, :name, :logo_url, :locale, :allowed_redirect_domain_names, :allowed_redirect_uris,
                :admin_user_ids, :legacy_account_authentication_url, :legacy_account_forgot_password_url,
                :well_known_unavailable

  validates :legacy_account_authentication_url, format: { with: /\Ahttps/ }, allow_nil: true

  # A party's id (the client_id) is a bare domain name: labels of letters,
  # digits and hyphens, a top-level label that starts with a letter (so never
  # an IP literal), and nothing else — no port, path, query or userinfo. The
  # well-known url built from it then always means https on port 443 of that
  # domain. Anything else is no party at all.
  DOMAIN_NAME = /\A(?=.{1,253}\z)(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z](?:[a-z0-9-]{0,61}[a-z0-9])?\z/i

  def self.find(id)
    return nil if id.blank?
    return nil if public_destinations_only && !id.match?(DOMAIN_NAME)

    new(well_knowns(well_known_url(id)).merge({ id: id }))
  end

  def self.well_known_url(id)
    "https://#{id}/.well-known/promise.json"
  end

  # Every sign-in depends on this fetch (it carries the redirect_uri
  # whitelist), so a transient outage at the party's site must not become a
  # hard login failure: fall back to the last successfully fetched config,
  # and only when there is none flag the party as unavailable so
  # redirect_uri can raise WellKnownUnavailable instead of the misleading
  # InvalidRedirectUri.
  def self.well_knowns(url)
    response = fetch(url)
    status = response&.status

    if status.nil? || status >= 500
      stale = Rails.cache.read(last_good_well_knowns_key(url))
      return stale unless stale.nil?

      return { well_known_unavailable: true }
    end

    parsed = JSON.parse(response.body || '')
    Rails.cache.write(last_good_well_knowns_key(url), parsed, expires_in: 3.days) if status == 200 && parsed.is_a?(Hash)
    parsed
  rescue JSON::ParserError
    {}
  end

  def self.last_good_well_knowns_key(url)
    "relying_party/last_good_well_knowns/#{url}"
  end

  def well_knowns
    self.class.well_knowns(well_known_url)
  end

  def http_headers
    self.class.fetch(well_known_url)&.headers
  end

  def well_known_url
    self.class.well_known_url(id)
  end

  def administratable?(user_id)
    admin_user_ids&.include?(user_id)
  end

  def secret_key_base64
    message = ENV['PROMISE_RELYING_PARTY_KEY_SALT'] + id
    Base64.strict_encode64 RbNaCl::Hash.sha256(message)
  end

  # Every outbound request goes to a host the party chose, so none may hold
  # a Puma thread for long: 3 s to connect, 5 s per read, and FETCH_DEADLINE
  # for the whole fetch including retries and redirects (a server that drips
  # one byte every few seconds never trips the read timeout). Bodies are
  # streamed and cut off past MAX_RESPONSE_BYTES, whatever Content-Length says.
  OPEN_TIMEOUT = 3
  READ_TIMEOUT = 5
  FETCH_DEADLINE = 10
  MAX_RESPONSE_BYTES = 1_048_576 # 1MB

  mattr_accessor :open_timeout, default: OPEN_TIMEOUT
  mattr_accessor :read_timeout, default: READ_TIMEOUT
  mattr_accessor :fetch_deadline, default: FETCH_DEADLINE

  # Outbound requests only go to public addresses (PublicDestination). Off in
  # development, where parties run on localhost. Tests stub the resolver.
  mattr_accessor :public_destinations_only, default: !Rails.env.development?
  mattr_accessor :resolver, default: ->(host) { Resolv.getaddresses(host) }

  def self.http_client(follow_redirects: true, cache: true)
    Faraday.new(request: { open_timeout: open_timeout, read_timeout: read_timeout }) do |builder|
      # JSON, not Marshal: the cached responses come from the parties' own
      # servers, and Marshal.load of anything that could be tampered with is
      # a code-execution risk the day the cache moves to a shared store.
      builder.use :http_cache, store: Rails.cache, logger: Rails.logger, serializer: BinarySafeJson if cache
      builder.use FaradayMiddleware::FollowRedirects if follow_redirects
      # A single dropped connection mid-login must not fail the sign-in —
      # retry twice (0.2s, 0.4s) before giving up.
      builder.request :retry, max: 2, interval: 0.2, backoff_factor: 2,
                              methods: %i[get head],
                              retry_statuses: [500, 502, 503, 504],
                              exceptions: [Faraday::ConnectionFailed, Faraday::SSLError, Faraday::TimeoutError,
                                           Errno::ETIMEDOUT, Net::ReadTimeout, 'Timeout::Error']
      builder.use PublicDestination, resolver: resolver if public_destinations_only
      builder.use BoundedBody, max_bytes: MAX_RESPONSE_BYTES
      builder.adapter PinnedNetHttp
    end
  end

  # nil when the party can't be reached in time or answers with too much;
  # callers treat that like an outage (well_knowns falls back to its cache).
  def self.fetch(url, **client_options)
    request(:get, url, **client_options)
  end

  def self.head(url, **client_options)
    request(:head, url, **client_options)
  end

  def self.request(method, url, **client_options)
    Timeout.timeout(fetch_deadline) { http_client(**client_options).public_send(method, url) }
  rescue Faraday::RetriableResponse => e
    # The retry middleware exhausted its attempts on a retry_statuses code
    # (5xx). Hand back the final response so callers see the status instead
    # of an exception — a party whose site 5xxes must degrade, not crash.
    e.response
  rescue PublicDestination::Refused => e
    Rails.logger.warn "Refused outbound request to a relying party: #{e.message}"
    nil
  rescue Faraday::SSLError, Faraday::ConnectionFailed, Faraday::TimeoutError, Net::ReadTimeout, Timeout::Error,
         BoundedBody::TooLarge
    nil
  end

  MAX_LOGO_BYTES = 1_048_576 # 1MB
  LOGO_CACHE_TTL = 1.hour

  # The logo inlined as a data: URI, or nil. The HEAD request is only a cheap
  # gate so we don't download something big or something that isn't an image;
  # what we inline is decided by the GET itself, whose body is cut off past
  # 1MB as it streams in. CDN edges can serve stale HEAD headers (BunnyCDN
  # once answered with the length of an old 404 page), so the two responses
  # are not required to agree. Redirects are not followed: the logo comes from
  # the url the party published or not at all. Only a validated logo is
  # cached, so a failed download is retried on the next page view.
  def logo_data
    return nil unless logo_url.present?

    cache_key = "relying_party/logo_data/#{logo_url}"
    cached = Rails.cache.read(cache_key)
    return cached unless cached.nil?

    data = download_logo
    Rails.cache.write(cache_key, data, expires_in: LOGO_CACHE_TTL) if data
    data
  end

  def download_logo
    head = self.class.head(logo_url, follow_redirects: false, cache: false)
    return nil unless head
    return nil if head.headers['content-length'].to_i >= MAX_LOGO_BYTES
    return nil unless head.headers['content-type'].to_s.start_with?('image/')

    response = self.class.fetch(logo_url, follow_redirects: false, cache: false)
    return nil unless response&.status == 200

    mime = response.headers['content-type'].to_s
    return nil unless mime.start_with?('image/')

    body = response.body.to_s
    return nil if body.empty? || body.bytesize >= MAX_LOGO_BYTES

    length = response.headers['content-length']
    return nil if length && length.to_i != body.bytesize

    "data:#{mime};base64,#{Base64.strict_encode64(body)}"
  end

  def supports_legacy_accounts?
    legacy_account_authentication_url.present? &&
      legacy_account_forgot_password_url.present?
  end

  def knows_legacy_account?(_email)
    false
  end

  def legacy_account_user_id_for(email, password)
    return nil unless supports_legacy_accounts?
    return nil unless valid?

    response = self.class.fetch(legacy_account_authentication_url, query: {
                                  email: email,
                                  password: password
                                })

    return nil if response&.code != 200

    JSON.parse(response.body)['user_id']
  end

  def name
    @name || id
  end

  def local_hosts
    ['127.0.0.1', /localhost$/]
  end

  def included?(array, value)
    array.each do |str_or_reg|
      if str_or_reg.is_a?(String)
        return true if str_or_reg == value
      elsif str_or_reg.match?(value)
        return true
      end
    end
    false
  end

  def local_host?(uri)
    included?(local_hosts, uri.host)
  end

  def allowed_redirect_domain_names
    ((@allowed_redirect_domain_names || []) + [id] + local_hosts)
  end

  def allowed_redirect_host?(uri)
    included?(allowed_redirect_domain_names, uri.host)
  end

  def allowed_scheme?(uri)
    allowed_schemes = ['https']
    allowed_schemes << 'http' if local_host?(uri)
    allowed_schemes.include?(uri.scheme)
  end

  # The name comes from the party's own promise.json: escape it before
  # adding the non-breaking spaces.
  def name_html
    ERB::Util.html_escape(name).gsub(' ', '&nbsp;').html_safe
  end

  def default_redirect_uri
    "https://#{id}/authenticate"
  end

  def allowed_uri?(uri)
    @allowed_redirect_uris&.include?(uri.to_s.split('?').first)
  end

  def redirect_uri(id_token:, login_configuration:)
    url = login_configuration[:redirect_uri] || default_redirect_uri
    uri = URI.parse(url)

    unless allowed_uri?(uri) || (allowed_scheme?(uri) && allowed_redirect_host?(uri))
      raise WellKnownUnavailable.new(url) if well_known_unavailable

      raise InvalidRedirectUri.new(url)
    end

    new_query_ar = URI.decode_www_form(uri.query || '') << ['id_token', id_token]
    uri.query = URI.encode_www_form(new_query_ar)
    uri.to_s
  end
end
