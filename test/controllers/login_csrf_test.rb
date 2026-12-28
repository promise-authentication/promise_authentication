require 'test_helper'

# Login CSRF: a third-party page auto-submits a form to /authenticate with
# the attacker's credentials, signing the victim in as the attacker. A
# session-bound CSRF token can't stop it here, because some in-app browsers
# keep no cookies at all and must still be able to sign in, so the check
# uses the headers browsers set themselves.
class LoginCsrfTest < ActionDispatch::IntegrationTest
  BROWSER = { 'User-Agent' => 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36' }.freeze

  setup do
    Authentication::Services::Authenticate.new(email: 'attacker@example.com', password: 'secret').register!
    Authentication::Services::Authenticate.new(email: 'victim@example.com', password: 'secret').register!
  end

  def signed_in_email
    ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash).encrypted[:email]
  end

  def sign_in(email, headers = {})
    post authenticate_url, params: { email: email, password: 'secret', remember_me: 1 }, headers: BROWSER.merge(headers)
  end

  test 'a cross-site post neither signs in nor signs the current user out' do
    sign_in 'victim@example.com', 'Sec-Fetch-Site' => 'same-origin'
    assert_equal 'victim@example.com', signed_in_email

    sign_in 'attacker@example.com', 'Sec-Fetch-Site' => 'cross-site', 'Origin' => 'https://evil.example'

    assert_redirected_to verify_password_url(email: 'attacker@example.com', remember_me: '1')
    assert_equal 'victim@example.com', signed_in_email
    assert_equal 'cross_site_refused', Ahoy::Event.where(name: 'sign_in_step').order(:id).last.properties['step']
  end

  test 'a post from a sibling subdomain is refused too' do
    sign_in 'attacker@example.com', 'Sec-Fetch-Site' => 'same-site'

    assert_nil signed_in_email
  end

  test 'without Sec-Fetch-Site, a foreign or opaque Origin is refused' do
    sign_in 'attacker@example.com', 'Origin' => 'https://evil.example'
    assert_nil signed_in_email

    sign_in 'attacker@example.com', 'Origin' => 'null'
    assert_nil signed_in_email
  end

  test 'the own form signs in, by either header' do
    sign_in 'victim@example.com', 'Sec-Fetch-Site' => 'same-origin', 'Origin' => 'http://www.example.com'
    assert_equal 'victim@example.com', signed_in_email

    reset!
    sign_in 'victim@example.com', 'Origin' => 'http://www.example.com'
    assert_equal 'victim@example.com', signed_in_email
  end

  test 'a browser that sends neither header can still sign in' do
    sign_in 'victim@example.com'

    assert_equal 'victim@example.com', signed_in_email
  end

  test 'signing in to a relying party needs no cookie from before' do
    # An in-app browser without cookies arrives with nothing stored; the
    # id_token travels in the redirect, so no session is needed.
    Trust::Certificate.generate_key_pair!
    Authentication::RelyingParty.stub :fetch, nil do
      post authenticate_url, params: { email: 'victim@example.com', password: 'secret', client_id: 'party.com' },
                             headers: { 'Sec-Fetch-Site' => 'same-origin' }
    end

    assert_match %r{\Ahttps://party\.com/.*[?&]id_token=}, response.redirect_url
  end
end
