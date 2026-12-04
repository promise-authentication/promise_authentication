# Rate limits for the endpoints that cost real work (Argon2 password
# hashing), send mail, or check a guessable secret. Built on Rails'
# own rate_limit: a fixed window counter per key in the cache store.
#
# The store is the app's cache (memory_store in production: one counter
# set per dyno, emptied by each deploy or restart — fine while there is
# one web dyno). The test env's cache is a null store, which never
# limits; tests swap in a MemoryStore via RateLimitConcern.store=.
module RateLimitConcern
  extend ActiveSupport::Concern

  class << self
    attr_writer :store

    def store
      @store || Rails.cache
    end
  end

  # Rails' rate_limit takes its store when the controller class loads.
  # This stand-in looks the store up per request, so it can be swapped.
  STORE = Object.new.tap do |store|
    def store.increment(...) = RateLimitConcern.store.increment(...)
  end

  class_methods do
    # name: a stable label, part of the counter key and of the log line.
    # by:   the bucket, evaluated in the controller (default: client IP).
    # page: false answers a bare 429 (status polls, JSON), true renders
    #       the friendly page.
    def limit_requests(name, to:, within:, by: -> { request.remote_ip }, page: true, **options)
      rate_limit(to:, within:, by:, name:, store: STORE, **options,
                 with: -> { rate_limited!(name, within, instance_exec(&by), page:) })
    end
  end

  private

  # Bucket key for an e-mail address: the same hash the database keys
  # accounts by, so the cleartext address never becomes a cache key.
  def rate_limit_email_key(email)
    email.present? ? Authentication::HashedEmail.from_cleartext(email) : 'none'
  end

  def post_request?
    request.post?
  end

  def rate_limited!(name, within, key, page:)
    note_rate_limited(name, within, key)

    response.set_header('Retry-After', within.to_i.to_s)
    if page
      render 'rate_limits/show', layout: 'authentication', status: :too_many_requests
    else
      head :too_many_requests
    end
  end

  # Logged and counted once per bucket and window, not per refused
  # request: a flood must not turn into a flood of log lines and event
  # rows. Records the limit's name only — never the IP or the address.
  def note_rate_limited(name, within, key)
    noted = RateLimitConcern.store.increment(
      ['rate-limit-noted', controller_path, name, key].join(':'), 1, expires_in: within
    )
    return unless noted == 1

    Rails.logger.warn "Rate limit hit: #{controller_path}/#{name}"
    ahoy.track 'rate_limited', limit: "#{controller_path}/#{name}", relying_party_id: relying_party&.id
  end
end
