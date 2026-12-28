class Ahoy::Store < Ahoy::DatabaseStore
  def authenticate(data)
    # disables automatic linking of visits and users
  end

  # Landing page and referrer would otherwise be stored verbatim, tokens,
  # e-mail addresses and codes included (see TrackedUrl). Here, not in a
  # controller: Ahoy.api lets anyone POST a visit with any landing_page.
  def track_visit(data)
    super(data.merge(
      landing_page: TrackedUrl.scrub(data[:landing_page], own_host: request.host),
      referrer: TrackedUrl.scrub(data[:referrer], own_host: request.host)
    ))
  end
end

# set to true for JavaScript tracking
Ahoy.api = true
Ahoy.mask_ips = true
Ahoy.cookies = false
# No geocoding: nothing reads the geo columns, and the lookups would send
# masked visitor IPs to ipinfo.io — over plain HTTP, keyless — making it a
# data processor for data we never use.
Ahoy.geocode = false
