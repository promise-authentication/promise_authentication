require 'test_helper'

class SecurityHeadersTest < ActionDispatch::IntegrationTest
  test 'pages are served with an enforced Content-Security-Policy' do
    get login_path

    csp = response.headers['Content-Security-Policy']
    assert csp, 'enforced, not just Content-Security-Policy-Report-Only'
    assert_nil response.headers['Content-Security-Policy-Report-Only']
    assert_includes csp, "default-src 'self'"
    assert_includes csp, "frame-ancestors 'none'"
    assert_includes csp, "object-src 'none'"
    assert_match %r{script-src 'self' https://challenges\.cloudflare\.com 'nonce-[^']+'}, csp
  end

  test 'inline scripts carry the nonce from the policy' do
    get login_path

    nonce = response.headers['Content-Security-Policy'][/'nonce-([^']+)'/, 1]
    inline = response.body.scan(/<script(?![^>]*\bsrc=)[^>]*>/)
    assert inline.any?
    inline.each { |tag| assert_includes tag, %(nonce="#{nonce}") }
  end

  test 'the nonce stays the same across a visit, as Turbolinks needs' do
    get login_path
    first = response.headers['Content-Security-Policy'][/'nonce-([^']+)'/, 1]
    get privacy_path
    assert_equal first, response.headers['Content-Security-Policy'][/'nonce-([^']+)'/, 1]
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
end
