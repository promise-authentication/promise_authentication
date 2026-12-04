require 'test_helper'

# A relying party's name (and the rest of its promise.json) is chosen by
# whoever controls the domain, so every page showing it must escape it.
class RelyingPartyNameEscapingTest < ActionDispatch::IntegrationTest
  EVIL_NAME = '<script>alert(1)</script><img src=x onerror=alert(2)>'.freeze

  setup do
    stub_request(:get, 'https://evil.example/.well-known/promise.json')
      .to_return(status: 200, body: { name: EVIL_NAME, locale: 'en' }.to_json,
                 headers: { 'Content-Type' => 'application/json', 'X-Evil' => '<b>bold</b>' })
  end

  def assert_no_injected_markup
    assert_no_match(/<script>alert/, response.body)
    assert_no_match(/<img src=x/, response.body)
    assert_no_match(/<b>bold/, response.body)
    assert_select 'img[onerror]', false
  end

  test 'the relying party guide escapes the name, the fetched config and its headers' do
    get admin_relying_party_path(id: 'evil.example')
    assert_response :success

    assert_no_injected_markup
    assert_includes response.body,
                    '&lt;script&gt;alert(1)&lt;/script&gt;&lt;img&nbsp;src=x&nbsp;onerror=alert(2)&gt;'
    assert_includes response.body, '&lt;b&gt;bold&lt;/b&gt;'
  end

  test 'the login page escapes the name' do
    get login_with_relying_party_path(client_id: 'evil.example')
    assert_response :success

    assert_no_injected_markup
    assert_includes response.body, '&lt;script&gt;alert(1)&lt;/script&gt;'
  end

  test 'the password page escapes the name' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    get verify_password_path(email: 'hello@world.com', client_id: 'evil.example')
    assert_response :success

    assert_no_injected_markup
    assert_includes response.body, '&lt;script&gt;alert(1)&lt;/script&gt;'
  end
end
