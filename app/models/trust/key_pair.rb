class Trust::KeyPair < ActiveResource::Base
  self.site = ENV['PROMISE_KEY_REGISTRY_API_ROOT']

  # The registry's secret goes in a header, so it never appears in a URL
  # (and with that in request logs).
  def self.headers
    secret = ENV['PROMISE_KEY_REGISTRY_API_SECRET']
    secret.present? ? super.merge('Authorization' => "Bearer #{secret}") : super
  end
end
