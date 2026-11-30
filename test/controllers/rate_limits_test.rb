require 'test_helper'

# The limits themselves are declared in each controller; test_helper gives
# every test a fresh MemoryStore, so the rest of the suite runs with them
# live too.
class RateLimitsTest < ActionDispatch::IntegrationTest
  def from(ip)
    { 'REMOTE_ADDR' => ip }
  end

  def sign_in_attempt(email, ip: '203.0.113.1')
    # A browser user agent: Ahoy skips what it takes for bots.
    post authenticate_url, params: { email: email, password: 'guess' }, env: from(ip),
                           headers: { 'User-Agent' => 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36' }
  end

  def pending_code(email)
    # resend_count at the max: wrong codes then answer without new mail.
    EmailVerificationCode.create!(id: Authentication::HashedEmail.from_cleartext(email), code: 'ab7k',
                                  resend_count: Authentication::Services::PrepareEmailForValidation::MAX_RESENDS)
  end

  def guess_code(email, ip:, code: 'zzzz')
    post verify_email_registrations_url, params: { email: email, email_verification_code: code }, env: from(ip)
  end

  test 'sign-in attempts from one IP are limited, other IPs are not' do
    30.times { |i| sign_in_attempt("person#{i}@example.com") }
    assert_response :redirect

    sign_in_attempt('person30@example.com')
    assert_response :too_many_requests
    assert_equal 5.minutes.to_i.to_s, response.headers['Retry-After']
    assert_select 'h2', 'Slow down a little'
    assert_select 'a[href=?]', login_path

    sign_in_attempt('person30@example.com', ip: '203.0.113.2')
    assert_response :redirect
  end

  test 'the IP limit resets after its window' do
    31.times { |i| sign_in_attempt("person#{i}@example.com") }
    assert_response :too_many_requests

    travel 5.minutes + 1.second
    sign_in_attempt('person31@example.com')
    assert_response :redirect
  end

  test 'sign-in attempts against one account are limited across IPs' do
    10.times { |i| sign_in_attempt('target@example.com', ip: "198.51.100.#{i}") }
    assert_response :redirect

    sign_in_attempt('target@example.com', ip: '198.51.100.99')
    assert_response :too_many_requests
    # The account is keyed case-insensitively, like the account itself.
    sign_in_attempt(' Target@Example.com ', ip: '198.51.100.98')
    assert_response :too_many_requests

    sign_in_attempt('someone.else@example.com', ip: '198.51.100.99')
    assert_response :redirect

    travel 15.minutes + 1.second
    sign_in_attempt('target@example.com', ip: '198.51.100.99')
    assert_response :redirect
  end

  test 'a limit is logged and counted once per window, without personal data' do
    logged = []
    log = ->(message) { logged << message }

    Rails.logger.stub(:warn, log) do
      12.times { |i| sign_in_attempt('target@example.com', ip: "198.51.100.#{i}") }
    end

    assert_equal ['Rate limit hit: authentication/account'], logged
    events = Ahoy::Event.where(name: 'rate_limited')
    assert_equal 1, events.count
    assert_equal 'authentication/account', events.sole.properties['limit']
    assert_not_includes events.sole.properties.to_json, 'target'
  end

  test 'the limited page speaks Danish' do
    31.times { |i| post authenticate_url(locale: 'da'), params: { email: "p#{i}@example.com" }, env: from('203.0.113.1') }
    assert_response :too_many_requests
    assert_select 'h2', 'Lige et øjeblik'
  end

  test 'recovery mails to one address are limited' do
    assert_emails 5 do
      6.times { |i| post '/password/recover', params: { email: 'target@example.com' }, env: from("198.51.100.#{i}") }
    end
    assert_response :too_many_requests

    post '/password/recover', params: { email: 'other@example.com' }, env: from('198.51.100.7')
    assert_redirected_to wait_password_path
  end

  test 'verification mails to one address are limited' do
    5.times { |i| post verify_human_registrations_url, params: { email: 'new@example.com' }, env: from("198.51.100.#{i}") }
    assert_redirected_to verify_email_registrations_url(email: 'new@example.com')

    post verify_human_registrations_url, params: { email: 'new@example.com' }, env: from('198.51.100.9')
    assert_response :too_many_requests

    # Looking at the page is not limited, only sending.
    get verify_human_registrations_url(email: 'new@example.com'), env: from('198.51.100.9')
    assert_response :success
  end

  test 'guessing the verification code is limited per address, across both code steps' do
    pending_code('new@example.com')

    10.times { |i| guess_code('new@example.com', ip: "198.51.100.#{i}") }
    5.times do |i|
      post create_password_registrations_url, env: from("198.51.100.#{20 + i}"),
                                              params: { email: 'new@example.com', email_verification_code: 'zzzz',
                                                        password: 'secret', password_confirmation: 'secret' }
    end
    assert_redirected_to verify_email_registrations_url(email: 'new@example.com')

    # Even the right code waits now: the attacker can't tell a hit.
    guess_code('new@example.com', ip: '198.51.100.99', code: 'ab7k')
    assert_response :too_many_requests

    pending_code('other@example.com')
    guess_code('other@example.com', ip: '198.51.100.99', code: 'ab7k')
    assert_redirected_to create_password_registrations_url(email: 'other@example.com', email_verification_code: 'ab7k')
  end

  test 'code guesses for one address are capped per day' do
    pending_code('new@example.com')

    3.times do |round|
      15.times { |i| guess_code('new@example.com', ip: "198.51.#{round}.#{i}") }
      travel 15.minutes + 1.second
    end
    5.times { |i| guess_code('new@example.com', ip: "198.51.100.#{i}") }
    assert_response :success

    guess_code('new@example.com', ip: '198.51.100.99')
    assert_response :too_many_requests

    travel 1.day
    EmailVerificationCode.find_by_cleartext('new@example.com').destroy
    pending_code('new@example.com')
    guess_code('new@example.com', ip: '198.51.100.99')
    assert_response :success
  end

  test 'the status poll gets a bare 429' do
    pending_code('new@example.com')

    60.times { get status_registrations_url(email: 'new@example.com'), env: from('203.0.113.1') }
    assert_response :no_content

    get status_registrations_url(email: 'new@example.com'), env: from('203.0.113.1')
    assert_response :too_many_requests
    assert_empty response.body
  end

  test 'changing e-mail: code guesses for the new address are limited' do
    pending_code('new@example.com')

    15.times { |i| post '/email/verify', params: { email: 'new@example.com', email_verification_code: 'zzzz' }, env: from("198.51.100.#{i}") }
    assert_response :success

    post '/email/verify', params: { email: 'new@example.com', email_verification_code: 'ab7k' }, env: from('198.51.100.99')
    assert_response :too_many_requests
  end

  test 'setting a password from a recovery link is limited per IP' do
    10.times { post token_recoveries_path(token_id: 'unknown', new_password: 'x'), env: from('203.0.113.1') }
    assert_redirected_to root_path

    post token_recoveries_path(token_id: 'unknown', new_password: 'x'), env: from('203.0.113.1')
    assert_response :too_many_requests
  end

  test 'CSP reports are limited per IP' do
    61.times { post csp_reports_path, params: '{}', headers: { 'Content-Type' => 'application/csp-report' }, env: from('203.0.113.1') }
    assert_response :too_many_requests
  end

  test 'Heroku: the client IP is the last X-Forwarded-For entry, not one the client made up' do
    # Heroku's router connects from a private address and appends the
    # address it saw; a client can only prepend its own fake entries.
    31.times do |i|
      post authenticate_url, params: { email: "p#{i}@example.com" },
                             env: from('10.1.2.3').merge('HTTP_X_FORWARDED_FOR' => "192.0.2.#{i}, 203.0.113.1")
    end
    assert_response :too_many_requests

    post authenticate_url, params: { email: 'p@example.com' },
                           env: from('10.1.2.3').merge('HTTP_X_FORWARDED_FOR' => '203.0.113.2')
    assert_response :redirect
  end
end
