# Content-Security-Policy for every response. Inline <script> blocks need the
# per-request nonce (`nonce="<%= content_security_policy_nonce %>"`); inline
# event handlers (onclick=…) are not allowed — bind listeners in a script.
Rails.application.configure do
  config.content_security_policy do |policy|
    policy.default_src     :self
    # Cloudflare Turnstile loads its script and renders in an iframe.
    policy.script_src      :self, 'https://challenges.cloudflare.com'
    policy.frame_src       'https://challenges.cloudflare.com'
    policy.connect_src     :self
    # Relying parties' logos come from their own sites.
    policy.img_src         :self, :data, :https
    policy.font_src        :self, :data
    # Style attributes and the per-user colour <style> are inline; scripts
    # are where XSS hurts.
    policy.style_src       :self, :unsafe_inline
    policy.object_src      :none
    policy.base_uri        :self
    policy.frame_ancestors :none
    # No form-action: the go_to form ends in a redirect to the relying
    # party (any https site or app scheme), and form-action covers redirects.
    policy.report_uri      '/csp-reports'
  end

  # Report-only for a first week in production: browsers report what the
  # policy would block to /csp-reports (see `rake csp:report`) instead of
  # blocking it. Enforce once the reports are clean.
  config.content_security_policy_report_only = true

  # One random nonce per browser, kept in its own cookie, not a fresh value
  # per request: Turbolinks fetches the next page and re-creates its scripts
  # with that page's nonce, while the CSP stays the one the first page was
  # loaded with. Not the session id either: /login resets the session, which
  # broke every inline script on a login page reached through Turbolinks.
  config.content_security_policy_nonce_generator = lambda do |request|
    jar = request.cookie_jar
    jar[:csp_nonce].presence || SecureRandom.base64(16).tap do |nonce|
      jar[:csp_nonce] = { value: nonce, httponly: true, secure: Rails.env.production?, same_site: :lax }
    end
  end
  config.content_security_policy_nonce_directives = %w[script-src]
end
