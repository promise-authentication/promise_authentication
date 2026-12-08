class Ahoy::Store < Ahoy::DatabaseStore
  def authenticate(data)
    # disables automatic linking of visits and users
  end

  # A visit records the URL it started on. A sign-in started by a DPoP
  # client carries `dpop_jkt`, the thumbprint of the device key: an
  # identifier of the device, which the statistics must not keep.
  def track_visit(data)
    data[:landing_page] = self.class.without_device_key(data[:landing_page])
    data[:referrer] = self.class.without_device_key(data[:referrer])
    super
  end

  def self.without_device_key(url)
    return url unless url.to_s.include?('dpop_jkt')

    uri = URI.parse(url)
    query = URI.decode_www_form(uri.query.to_s).reject { |name, _value| name == 'dpop_jkt' }
    uri.query = query.empty? ? nil : URI.encode_www_form(query)
    uri.to_s
  rescue URI::InvalidURIError, ArgumentError
    url.to_s.split('?').first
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
