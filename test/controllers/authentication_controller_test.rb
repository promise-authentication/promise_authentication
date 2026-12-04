require 'test_helper'

class AuthenticationControllerTest < ActionDispatch::IntegrationTest
  test 'the login screen' do
    get login_url
    assert_response :success

    assert_select 'input#email'
  end

  test 'the login screen with relying party' do
    get login_url, params: { relying_party_id: 'example.com' }
    assert_response :success

    assert_select 'input#email'
    assert_select 'h2', 'Sign in'
  end

  test 'authenticating with nothing' do
    post authenticate_url
    assert_response :redirect
  end

  test 'authentication with non existing email' do
    post authenticate_url,
         params: { email: 'hello@world.com', password: 'secret', remember_me: 1 }
    assert_redirected_to login_url(email: 'hello@world.com', remember_me: '1')
    jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
    assert_nil jar.encrypted[:user_id]
  end

  test 'authentication with no relying party' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!

    post authenticate_url,
         params: { email: 'hello@world.com', password: 'secret', remember_me: 1 }

    jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
    user_id = jar.encrypted[:user_id]
    vault_key = Base64.strict_decode64(jar.encrypted[:vault_key_base64])
    email = jar.encrypted[:email]

    assert_equal 'hello@world.com', email
    assert Authentication::Vault.personal_data(user_id, vault_key)
  end

  test 'logout' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!

    post authenticate_url, params: { email: 'hello@world.com', password: 'secret', remember_me: 1 }

    jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
    assert jar.encrypted[:user_id]

    delete logout_url

    jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
    assert_nil jar.encrypted[:user_id]
    assert_nil jar.encrypted[:vault_key_base64]
    assert_nil jar.encrypted[:email]
  end

  test 'logout shows where the relying party sends the user instead of redirecting' do
    get logout_url(client_id: 'example.com', redirect_uri: 'https://evil.example/path')
    assert_response :success
    assert_select 'strong', 'evil.example'
    assert_select 'a#continue_after_logout[href=?]', 'https://evil.example/path'

    get logout_url(client_id: 'example.com', redirect_uri: 'oase://')
    assert_response :success
    assert_select 'strong', 'oase://'
    assert_select 'a#continue_after_logout[href=?]', 'oase://'
  end

  test 'logout without a usable redirect_uri goes to login' do
    ['javascript:alert(1)', 'JavaScript:alert(1)', 'data:text/html,hi', 'file:///etc/passwd', '/relative', 'https://', 'not a uri', ''].each do |uri|
      get logout_url(redirect_uri: uri)
      assert_redirected_to login_path(redirect_uri: uri), uri
    end

    delete logout_url
    assert_redirected_to login_path
  end

  test 'authentication with relying party' do
    Trust::Certificate.generate_key_pair!

    Authentication::RelyingParty.stub :fetch, nil do
      Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
      post authenticate_url,
           params: { email: 'hello@world.com', password: 'secret',
                     client_id: 'party.com', remember_me: 1 }
    end

    jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
    user_id = jar.encrypted[:user_id]
    vault_key = Base64.strict_decode64(jar.encrypted[:vault_key_base64])
    email = jar.encrypted[:email]

    assert_equal 'hello@world.com', email
    assert Authentication::Vault.personal_data(user_id, vault_key)
  end

  test 'showing email after login' do
    Trust::Certificate.generate_key_pair!

    Authentication::RelyingParty.stub :fetch, nil do
      Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!

      post authenticate_url, params: {
        email: 'hello@world.com',
        password: 'secret',
        client_id: 'party.com',
        remember_me: 1
      }
      # It will redirect to the relying party
      assert_redirected_to %r(\Ahttps://party.com/authenticate)

      get confirm_path(client_id: 'party.com')
      assert_response :success

      assert_select 'p', /hello@world\.com/
    end
  end

  test 'relying party with legacy accounts and no existing account' do
    email = 'hello@world.com'
    password = 'secr2t'
    relying_party_id = 'example.com'

    relying_party = Minitest::Mock.new
    relying_party.expect :locale, nil
    relying_party.expect :id, relying_party_id
    relying_party.expect :id, relying_party_id
    relying_party.expect :knows_legacy_account?, true, [email]
    relying_party.expect :knows_legacy_account?, true, [email]
    relying_party.expect :legacy_account_user_id_for, 'leguid', [email, password]
    relying_party.expect :legacy_account_user_id_for, 'leguid', [email, password]
    relying_party.expect :present?, true
    relying_party.expect :id, relying_party_id
    # sign_in_step events for signed_in and handed_off
    relying_party.expect :id, relying_party_id
    relying_party.expect :id, relying_party_id
    relying_party.expect :redirect_uri, 'https://example.com/hello' do |kwargs|
      kwargs[:id_token].is_a?(Authentication::IdToken) && 
      kwargs[:login_configuration].is_a?(ActionController::Parameters)
    end

    Authentication::RelyingParty.stub :find, relying_party do
      Authentication::Services::Authenticate.new(email: email, password: password).register!

      post authenticate_url,
           params: { email: email, password: password, client_id: relying_party_id,
                     remember_me: 1 }

      jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
      user_id = jar.encrypted[:user_id]
      vault_key = Base64.strict_decode64(jar.encrypted[:vault_key_base64])
      personal_data = Authentication::Vault.personal_data(user_id, vault_key)
      assert_equal personal_data.id_for(relying_party_id), 'leguid'

      # It will record that the password is known by relying party
      event = Rails.configuration.event_store.read.of_type(Authentication::Events::PasswordSet).last
      assert_equal event.data[:password_known_by_relying_party_id], relying_party_id

      assert_mock relying_party

      assert_redirected_to 'https://example.com/hello'
    end
  end

  test 'relying party with legacy accounts and an existing account' do
    Trust::Certificate.generate_key_pair!

    email = 'hello@world.com'
    password = 'secr2t'
    relying_party_id = 'example.com'

    # Create existing account
    Authentication::Services::Authenticate.new(email: email, password: password).register!
    post authenticate_url, params: { email: email, password: password }

    relying_party = Minitest::Mock.new
    relying_party.expect :locale, nil
    relying_party.expect :id, relying_party_id
    relying_party.expect :present?, true
    relying_party.expect :id, relying_party_id
    # sign_in_step events for signed_in and handed_off
    relying_party.expect :id, relying_party_id
    relying_party.expect :id, relying_party_id
    relying_party.expect :redirect_uri, 'https://example.com/hello' do |kwargs|
      kwargs[:id_token].is_a?(Authentication::IdToken) && 
      kwargs[:login_configuration].is_a?(ActionController::Parameters)
    end

    Authentication::RelyingParty.stub :find, relying_party do
      post authenticate_url, params: { email: email, password: password, client_id: relying_party_id, remember_me: 1 }

      jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
      user_id = jar.encrypted[:user_id]
      vault_key = Base64.strict_decode64(jar.encrypted[:vault_key_base64])
      personal_data = Authentication::Vault.personal_data(user_id, vault_key)
      assert personal_data.id_for(relying_party_id)

      # It will record that the password is knowns by relying party
      event = Rails.configuration.event_store.read.of_type(Authentication::Events::PasswordSet).last
      assert_nil event.data[:password_known_by_relying_party_id]

      assert_mock relying_party

      assert_redirected_to 'https://example.com/hello'
    end
  end

  test 'go_to with a custom-scheme redirect keeps the session for a retry' do
    Trust::Certificate.generate_key_pair!

    relying_party = Authentication::RelyingParty.new(
      id: 'example.com', name: 'Example', allowed_redirect_uris: ['example-app://authenticate']
    )
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secr2t').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secr2t' }

    iphone = { 'HTTP_USER_AGENT' => 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_4 like Mac OS X) AppleWebKit/605.1.15' }
    Authentication::RelyingParty.stub :find, relying_party do
      post go_to_url, params: { client_id: 'example.com', redirect_uri: 'example-app://authenticate' }, headers: iphone
      assert_match %r{\Aexample-app://authenticate\?id_token=}, response.redirect_url

      # The custom-scheme handoff may have gone nowhere (app hiccup,
      # dismissed prompt) — a second press must re-issue instead of
      # bouncing to login.
      post go_to_url, params: { client_id: 'example.com', redirect_uri: 'example-app://authenticate' }, headers: iphone
      assert_match %r{\Aexample-app://authenticate\?id_token=}, response.redirect_url
    end
  end

  test 'go_to attempts a custom-scheme handoff regardless of user agent' do
    Trust::Certificate.generate_key_pair!

    relying_party = Authentication::RelyingParty.new(
      id: 'example.com', name: 'Example', allowed_redirect_uris: ['example-app://authenticate']
    )
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secr2t').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secr2t' }

    # A desktop user agent is no proof the app is absent: tablets in
    # desktop-site mode report one (Samsung tablets do by default). The
    # confirm page handles a dead redirect reactively instead.
    desktop = { 'HTTP_USER_AGENT' => 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36' }
    Authentication::RelyingParty.stub :find, relying_party do
      post go_to_url, params: { client_id: 'example.com', redirect_uri: 'example-app://authenticate' }, headers: desktop
      assert_match %r{\Aexample-app://authenticate\?id_token=}, response.redirect_url

      # The session survives the attempt — confirm still renders for a retry.
      get confirm_path(client_id: 'example.com', redirect_uri: 'example-app://authenticate'), headers: desktop
      assert_response :success
    end
  end

  test 'go_to with a web redirect still forgets the session' do
    Trust::Certificate.generate_key_pair!

    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secr2t').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secr2t' }

    Authentication::RelyingParty.stub :fetch, nil do
      post go_to_url, params: { client_id: 'example.com', redirect_uri: 'https://example.com/hello' }
      assert_match %r{\Ahttps://example.com/hello\?id_token=}, response.redirect_url

      post go_to_url, params: { client_id: 'example.com', redirect_uri: 'https://example.com/hello' }
      assert_match %r{/login}, response.redirect_url
    end
  end

  test 'confirm shows the go-to button and a hidden fallback for a custom-scheme handoff' do
    relying_party = Authentication::RelyingParty.new(
      id: 'example.com', name: 'Example', allowed_redirect_uris: ['example-app://authenticate']
    )
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secr2t').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secr2t' }

    Authentication::RelyingParty.stub :find, relying_party do
      # Desktop user agent on purpose: the button must never be hidden by
      # UA sniffing — tablets in desktop-site mode report desktop UAs.
      get confirm_path(client_id: 'example.com', redirect_uri: 'example-app://authenticate'),
          headers: { 'HTTP_USER_AGENT' => 'Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36' }
      assert_response :success
      assert_select 'form[action*="go_to"]'
      assert_select '#app-handoff-fallback[hidden]'
    end
  end

  test 'confirm keeps the go-to button and skips the fallback for web handoffs' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secr2t').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secr2t' }

    Authentication::RelyingParty.stub :fetch, nil do
      get confirm_path(client_id: 'example.com', redirect_uri: 'https://example.com/hello')
      assert_response :success
      assert_select 'form[action*="go_to"]'
      assert_select '#app-handoff-fallback', count: 0
    end
  end

  test 'go_to with an unreachable party lands on confirm with a retry message' do
    Trust::Certificate.generate_key_pair!

    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secr2t').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secr2t' }

    # fetch fails and (null cache store) no last-good copy exists — the
    # custom-scheme uri can't be verified, but that's no reason to 500 a
    # signed-in user: confirm's go-to button is the retry.
    Authentication::RelyingParty.stub :fetch, nil do
      post go_to_url, params: { client_id: 'example.com', redirect_uri: 'example-app://authenticate' }
      assert_redirected_to confirm_path(client_id: 'example.com', redirect_uri: 'example-app://authenticate')

      follow_redirect!
      assert_response :success
      assert_select 'form[action*="go_to"]'
      assert_select '[role="alert"]'
    end
  end

  test 'go_to records that the id_token may be exchanged' do
    Trust::Certificate.generate_key_pair!
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secr2t').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secr2t' }

    Authentication::RelyingParty.stub :fetch, nil do
      post go_to_url, params: { client_id: 'example.com', redirect_uri: 'https://example.com/hello' }
    end

    id_token = Rack::Utils.parse_query(URI.parse(response.redirect_url).query)['id_token']
    payload, = JWT.decode(id_token, nil, false)
    grant = Oauth2::IdTokenGrant.find_unexpired(payload['jti'])

    assert_equal 'example.com', grant.relying_party_id
  end

  test 'go_to relying party' do
    Trust::Certificate.generate_key_pair!

    email = 'hello@world.com'
    password = 'secr2t'
    relying_party_id = 'example.com'
    Authentication::Services::Authenticate.new(email: email, password: password).register!

    post authenticate_url, params: { email: email, password: password }
    assert_response :redirect

    Authentication::RelyingParty.stub :fetch, nil do
      post go_to_url, params: { client_id: relying_party_id, nonce: 'abc', redirect_uri: 'https://example.com/hello' }
    end

    assert_response :redirect
    uri = URI.parse(response.redirect_url)

    assert_equal uri.host, 'example.com'
    assert_equal uri.path, '/hello'
    query = URI.decode_www_form(uri.query || '')
    assert_equal query[0][0], 'id_token'

    id_token = query[0][1]
    _payload, header = JWT.decode(id_token, nil, false)
    key = Trust::Certificate.current.public_key
    decoded_token = JWT.decode(id_token, key, true, { algorithm: header['alg'] }).first

    assert decoded_token['sub']
    assert decoded_token['iat']
    assert_equal decoded_token['nonce'], 'abc'
    assert_equal decoded_token['iss'], 'https://promiseauthentication.org'
    assert_equal decoded_token['aud'], 'example.com'

    # It will create an event

    stats = Statistics::SignInEvent.last
    assert_equal stats.user_id, decoded_token['sub']
    assert_equal stats.relying_party_id, decoded_token['aud']
    assert_equal stats.token_id, decoded_token['jti']
  end

  # Ahoy skips requests it takes for bots, and a bare test request looks like one.
  BROWSER = { 'User-Agent' => 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36' }.freeze

  test 'tracks sign-in steps without personal data' do
    Trust::Certificate.generate_key_pair!
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!

    Authentication::RelyingParty.stub :fetch, nil do
      post registrations_url, params: { email: 'hello@world.com', client_id: 'party.com' }, headers: BROWSER
      assert_redirected_to %r{/verify_password}

      post authenticate_url, params: { email: 'hello@world.com', password: 'wrong', client_id: 'party.com' },
                             headers: BROWSER
      post authenticate_url, params: { email: 'hello@world.com', password: 'secret', client_id: 'party.com' },
                             headers: BROWSER
    end

    events = Ahoy::Event.where(name: 'sign_in_step').order(:id)
    assert_equal %w[started password_failed signed_in handed_off], events.map { |e| e.properties['step'] }
    assert_equal ['party.com'], events.map { |e| e.properties['relying_party_id'] }.uniq
    assert_equal({ 'via' => 'password', 'handoff' => 'web' }, events.last.properties.slice('via', 'handoff'))
    assert_no_match 'hello@world.com', events.map { |e| e.properties.to_json }.join
  end

  test 'confirm without a relying party goes to redirect_to or the dashboard' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secret' }

    get confirm_path
    assert_redirected_to dashboard_path

    get confirm_path(redirect_to: '/password/edit')
    assert_redirected_to '/password/edit'

    get confirm_path(redirect_to: 'https://evil.example/')
    assert_redirected_to dashboard_path

    get confirm_path(redirect_to: '//evil.example/')
    assert_redirected_to dashboard_path
  end

  test 'relogin signs out and returns to login with the same configuration' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'secret', remember_me: 1 }

    delete relogin_path(client_id: 'example.com')

    assert_redirected_to login_path(client_id: 'example.com')
    jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
    assert_nil jar.encrypted[:user_id]
  end

  test 'authenticating with a blank password asks for the password' do
    post authenticate_url, params: { email: 'hello@world.com', password: '' }

    assert_redirected_to verify_password_path(email: 'hello@world.com')
    assert flash[:password_message].present?
    assert_nil flash[:email_message]
  end
end
