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
                :resource_audiences, :well_known_unavailable

  # What a party's promise.json may set. Any other key is ignored: a party
  # that adds one (for a newer Promise, or for itself) must not break its
  # own sign-in.
  WELL_KNOWN_KEYS = %w[
    name logo_url locale allowed_redirect_domain_names allowed_redirect_uris admin_user_ids
    legacy_account_authentication_url legacy_account_forgot_password_url resource_audiences
  ].freeze

  validates :legacy_account_authentication_url, format: { with: /\Ahttps/ }, allow_nil: true

  def self.find(id)
    return nil if id.blank?

    config = well_knowns(well_known_url(id))
    config = {} unless config.is_a?(Hash) # valid JSON, but not an object
    new(config.slice(*WELL_KNOWN_KEYS, :well_known_unavailable).merge({ id: id }))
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

  def self.http_client
    Faraday.new do |builder|
      # JSON, not Marshal: the cached responses come from the parties' own
      # servers, and Marshal.load of anything that could be tampered with is
      # a code-execution risk the day the cache moves to a shared store.
      builder.use :http_cache, store: Rails.cache, logger: Rails.logger, serializer: BinarySafeJson
      builder.use FaradayMiddleware::FollowRedirects
      # A single dropped connection mid-login must not fail the sign-in —
      # retry twice (0.2s, 0.4s) before giving up.
      builder.request :retry, max: 2, interval: 0.2, backoff_factor: 2,
                              methods: %i[get head],
                              retry_statuses: [500, 502, 503, 504],
                              exceptions: [Faraday::ConnectionFailed, Faraday::SSLError, Faraday::TimeoutError,
                                           Errno::ETIMEDOUT, Net::ReadTimeout, 'Timeout::Error']
      builder.adapter Faraday.default_adapter
    end
  end

  def self.fetch(url)
    http_client.get(url)
  rescue Faraday::RetriableResponse => e
    # The retry middleware exhausted its attempts on a retry_statuses code
    # (5xx). Hand back the final response so callers see the status instead
    # of an exception — a party whose site 5xxes must degrade, not crash.
    e.response
  rescue Faraday::SSLError, Faraday::ConnectionFailed, Faraday::TimeoutError, Net::ReadTimeout
    nil
  end

  def self.head(url)
    http_client.head(url)
  rescue Faraday::RetriableResponse => e
    e.response
  rescue Faraday::SSLError, Faraday::ConnectionFailed, Faraday::TimeoutError, Net::ReadTimeout
    nil
  end

  def logo_data
    return nil unless logo_url.present?

    head = self.class.head(logo_url)
    size = head.headers['content-length'].to_i
    return nil if size.zero?
    return nil if size >= 1_048_576 # 1MB

    mime = head.headers['content-type']
    return nil unless mime.start_with?('image/')

    response = self.class.fetch(logo_url)

    return nil if response&.status != 200
    return nil if response&.headers&.[]('content-type') != mime
    return nil if response&.headers&.[]('content-length').to_i != size
    return nil if response&.body&.bytesize != size

    base64 = Base64.strict_encode64(response.body)
    "data:#{mime};base64,#{base64}"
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

  # May a token exchange (/oauth2/token) for a sign-in at this party name
  # `audience`? Only a resource server the party has registered in its
  # promise.json (`resource_audiences`), and only one on its own domain:
  #
  # - listed, so the exchange cannot produce a token for whatever a caller
  #   asks for;
  # - an https URL on the party's domain or a subdomain, so a party cannot
  #   register somebody else's resource server and present its own users
  #   there, and so the audience can never be a relying party id (the `aud`
  #   of an id_token): an exchanged token can never pass for an id_token.
  def allowed_resource_audience?(audience)
    return false unless Array(@resource_audiences).include?(audience)

    uri = URI.parse(audience)
    host = uri.host.to_s.downcase
    uri.scheme == 'https' && (host == id.downcase || host.end_with?(".#{id.downcase}"))
  rescue URI::InvalidURIError
    false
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
