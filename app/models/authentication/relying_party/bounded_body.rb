# Faraday middleware, placed right above the adapter, that streams the
# response body in chunks and gives up as soon as it grows past max_bytes.
# Content-Length is not consulted: a party's server can leave it out or lie.
# Everything above (cache, redirects, retry) sees an ordinary body.
class Authentication::RelyingParty::BoundedBody < Faraday::Middleware
  class TooLarge < Faraday::Error; end

  def initialize(app, max_bytes:)
    super(app)
    @max_bytes = max_bytes
  end

  def call(env)
    body = +''
    env.request.on_data = proc do |chunk, _size|
      body << chunk
      raise TooLarge, "response body exceeds #{@max_bytes} bytes" if body.bytesize > @max_bytes
    end
    response = @app.call(env)
    env.body = body
    response
  end
end
