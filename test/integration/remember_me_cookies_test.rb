require 'test_helper'

# The "remember me" cookies hold the user id and the vault key: scripts must
# not read them and other sites' POSTs must not carry them.
class RememberMeCookiesTest < ActionDispatch::IntegrationTest
  REMEMBER_ME = %w[user_id vault_key_base64 email].freeze

  setup do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
  end

  def set_cookie_lines
    Array(response.headers['Set-Cookie']).flat_map { |header| header.split("\n") }
  end

  def remember_me_set_cookies
    set_cookie_lines.select { |line| line.start_with?(*REMEMBER_ME.map { |name| "#{name}=" }) }
  end

  def assert_flagged(lines, names)
    assert_equal names.sort, lines.map { |line| line[/\A[^=]+/] }.sort
    lines.each do |line|
      assert_match(/; httponly/i, line)
      assert_match(/; samesite=lax/i, line)
      assert_match(/; expires=/i, line, 'stays a permanent cookie')
    end
  end

  def sign_in_remembered
    post authenticate_url, params: { email: 'hello@world.com', password: 'secret', remember_me: 1 }
    assert_redirected_to dashboard_path
  end

  test 'signing in with remember me sets httponly, SameSite=Lax cookies' do
    sign_in_remembered
    assert_flagged remember_me_set_cookies, REMEMBER_ME
  end

  test 'signing in without remember me sets no remember me cookies' do
    post authenticate_url, params: { email: 'hello@world.com', password: 'secret' }
    assert_empty remember_me_set_cookies
  end

  test 'cookies from before the flags get them on the next visit, once per session' do
    sign_in_remembered
    # A browser that signed in before the flags existed: its cookies are
    # unflagged and its session (which marks them as flagged) is gone.
    cookies.delete(Rails.application.config.session_options[:key])

    get dashboard_path
    assert_response :success
    assert_flagged remember_me_set_cookies, REMEMBER_ME

    get dashboard_path
    assert_response :success
    assert_empty remember_me_set_cookies
  end

  test 'changing the e-mail keeps the cookie flagged and permanent' do
    sign_in_remembered
    post email_path, params: { email: 'new@world.com' }
    code = EmailVerificationCode.find_by_cleartext('new@world.com')

    post email_path, params: { email: 'new@world.com', email_verification_code: code.code }
    assert_redirected_to dashboard_path
    assert_flagged remember_me_set_cookies, %w[email]
  end

  test 'changing the password keeps the vault key cookie flagged' do
    sign_in_remembered
    post password_path, params: { current_password: 'secret', new_password: 'new-secret' }
    assert_redirected_to login_path
    assert_flagged remember_me_set_cookies, %w[vault_key_base64]
  end
end
