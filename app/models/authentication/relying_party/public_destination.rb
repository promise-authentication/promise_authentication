# Faraday middleware that lets a request through only to a public address,
# over https on port 443. It sits below the redirect and retry middleware, so
# every hop of a redirect and every retry is checked again.
#
# The host is resolved here, every address it resolves to must be public, and
# the connection is pinned to the first of them (see PinnedNetHttp). A DNS
# answer that changes between this check and the connect (DNS rebinding)
# therefore can't send the request to an internal address.
#
# There is deliberately no allowlist of parties: any public domain may be a
# relying party without registering. What is refused is reaching inward —
# loopback, private networks, link-local (cloud metadata), CGNAT and the like.
class Authentication::RelyingParty::PublicDestination < Faraday::Middleware
  class Refused < Faraday::Error; end

  NON_PUBLIC = %w[
    0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12
    192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 192.168.0.0/16 198.18.0.0/15
    198.51.100.0/24 203.0.113.0/24 224.0.0.0/4 240.0.0.0/4
    ::/128 ::1/128 64:ff9b::/96 64:ff9b:1::/48 100::/64 2001::/32 2001:db8::/32
    2002::/16 fc00::/7 fe80::/10 ff00::/8
  ].map { |range| IPAddr.new(range) }.freeze

  def self.public_ip?(address)
    ip = IPAddr.new(address)
    ip = ip.native # ::ffff:10.0.0.1 is 10.0.0.1
    NON_PUBLIC.none? { |range| range.family == ip.family && range.include?(ip) }
  rescue IPAddr::InvalidAddressError
    false
  end

  def initialize(app, resolver:)
    super(app)
    @resolver = resolver
  end

  def call(env)
    url = env.url
    refuse(url, 'is not https') unless url.scheme == 'https'
    refuse(url, 'is not on port 443') unless url.port == 443
    refuse(url, 'carries credentials') if url.userinfo

    addresses = addresses_for(url.hostname)
    refuse(url, 'does not resolve') if addresses.empty?
    inward = addresses.reject { |address| self.class.public_ip?(address) }
    refuse(url, "resolves to #{inward.join(', ')}") if inward.any?

    env[:pinned_ip] = addresses.first
    @app.call(env)
  end

  private

  def addresses_for(host)
    IPAddr.new(host)
    [host]
  rescue IPAddr::InvalidAddressError
    @resolver.call(host).map(&:to_s).uniq
  end

  def refuse(url, reason)
    raise Refused, "#{url.scheme}://#{url.host}:#{url.port} #{reason}"
  end
end
