require 'test_helper'

class SecurityHeadersTest < ActionDispatch::IntegrationTest
  def csp_header = response.headers['Content-Security-Policy-Report-Only']

  test 'pages are served with a report-only Content-Security-Policy that reports to us' do
    get login_path

    csp = csp_header
    assert csp, 'report-only for the first week; enforce in a later PR'
    assert_nil response.headers['Content-Security-Policy']
    assert_includes csp, 'report-uri /csp-reports'
    assert_includes csp, "default-src 'self'"
    assert_includes csp, "frame-ancestors 'none'"
    assert_includes csp, "object-src 'none'"
    assert_match %r{script-src 'self' https://challenges\.cloudflare\.com 'nonce-[^']+'}, csp
  end

  test 'inline scripts carry the nonce from the policy' do
    get login_path

    nonce = csp_header[/'nonce-([^']+)'/, 1]
    inline = response.body.scan(/<script(?![^>]*\bsrc=)[^>]*>/)
    assert inline.any?
    inline.each { |tag| assert_includes tag, %(nonce="#{nonce}") }
  end

  def nonce = csp_header[/'nonce-([^']+)'/, 1]

  test 'the nonce stays the same across a visit, as Turbolinks needs' do
    get login_path
    first = nonce
    get privacy_path
    assert_equal first, nonce
  end

  # /login resets the session; a nonce tied to the session changed there and
  # every inline script on a login page reached through Turbolinks was blocked.
  test 'the nonce survives the session reset on the login page' do
    get privacy_path
    first = nonce
    get login_path
    get login_path(client_id: 'example.com')
    assert_equal first, nonce
  end

  test 'the nonce cookie is not readable by scripts' do
    get login_path

    set_cookie = Array(response.headers['Set-Cookie']).join("\n")
    assert_match(/csp_nonce=[^;]+;[^\n]*httponly/i, set_cookie)
    assert_match(/csp_nonce=[^;]+;[^\n]*samesite=lax/i, set_cookie)
  end

  test 'no page relies on inline event handlers or javascript: URLs' do
    offenders = Dir[Rails.root.join('app/views/**/*.erb')].select do |file|
      File.read(file).match?(/\son[a-z]+=["']|\bon[a-z]+: ["']|javascript:/)
    end
    assert_empty offenders.map { |f| f.delete_prefix("#{Rails.root}/") }
  end

  test 'pages are served with a Permissions-Policy' do
    get login_path

    assert_includes response.headers['Permissions-Policy'], 'camera=()'
    assert_nil response.headers['Feature-Policy']
  end

  test 'the session cookie is SameSite=Lax' do
    get login_path

    session_cookie = Array(response.headers['Set-Cookie']).join("\n").lines.grep(/_promise_authentication_session=/).first
    assert session_cookie, 'a session cookie is set'
    assert_match(/samesite=lax/i, session_cookie)
    assert_match(/httponly/i, session_cookie)
  end
end
