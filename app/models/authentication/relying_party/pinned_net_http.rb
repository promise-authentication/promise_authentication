# Faraday's Net::HTTP adapter, connecting to the address PublicDestination
# checked instead of resolving the host again. TLS still uses the host name
# (SNI and certificate verification), so only the TCP connect is pinned.
class Authentication::RelyingParty::PinnedNetHttp < Faraday::Adapter::NetHttp
  def net_http_connection(env)
    super.tap { |http| http.ipaddr = env[:pinned_ip] if env[:pinned_ip] }
  end
end
