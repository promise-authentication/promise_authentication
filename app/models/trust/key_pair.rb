class Trust::KeyPair < ActiveResource::Base
  self.site = ENV['PROMISE_KEY_REGISTRY_API_ROOT']

  # The registry's secret goes in a header, so it never appears in a URL
  # (and with that in request logs). Without PROMISE_KEY_REGISTRY_API_SECRET
  # the legacy form still works: the secret as the last segment of
  # PROMISE_KEY_REGISTRY_API_ROOT (…/api/<secret>).
  def self.headers
    secret = ENV['PROMISE_KEY_REGISTRY_API_SECRET']
    secret.present? ? super.merge('Authorization' => "Bearer #{secret}") : super
  end
end
