# The token exchange (RFC 8693) at /oauth2/token and the state it keeps.
module Oauth2
  def self.table_name_prefix
    'oauth2_'
  end
end
