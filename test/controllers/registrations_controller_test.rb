require 'test_helper'

class RegistrationsControllerTest < ActionDispatch::IntegrationTest
  test 'the login screen' do
    get new_registration_url
    assert_response :success

    assert_select 'input#email'
  end

  test 'redirect to turnstile' do
    post registrations_url, params: { email: 'hello@world.com' }
    assert_redirected_to verify_human_registrations_url(email: 'hello@world.com')
  end

  test 'when e-mail validation fails' do
    # If email validation fails
    post registrations_url, params: { email: 'hello@example.com' }
    # Show the form again
    assert_response :success

    # If you want to bypass it
    post registrations_url, params: { email: 'hello@example.com', email_validation_shown_for: 'hello@example.com' }
    assert_redirected_to verify_human_registrations_url(email: 'hello@example.com')

    # If you change it
    post registrations_url, params: { email: 'hello@gmail.com', email_validation_shown_for: 'hello@example.com' }
    assert_redirected_to verify_human_registrations_url(email: 'hello@gmail.com')

    # If you change the e-mail to something else, but also failing
    post registrations_url, params: { email: 'hello@gmail.dk', email_validation_shown_for: 'hello@example.com' }
    # Show the form again
    assert_response :success
  end

  test 'redirect to password if known' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post registrations_url, params: { email: 'hello@world.com' }
    assert_redirected_to verify_password_url(email: 'hello@world.com')
  end

  test 'redirect to password if known and now upcase' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post registrations_url, params: { email: 'Hello@world.com' }
    assert_redirected_to verify_password_url(email: 'Hello@world.com')
  end

  test 'redirect to password if known and then upcase' do
    Authentication::Services::Authenticate.new(email: 'Hello@world.com', password: 'secret').register!
    post registrations_url, params: { email: 'hello@world.com' }
    assert_redirected_to verify_password_url(email: 'hello@world.com')
  end

  test 'redirect to code if mail sent' do
    post verify_human_registrations_url, params: { email: 'hello@world.com' }
    post registrations_url, params: { email: 'hello@world.com' }
    assert_redirected_to verify_email_registrations_url(email: 'hello@world.com')
  end

  # test 'redirect to create password if e-mail is verified' do
  #   post verify_human_registrations_url, params: { email: 'hello@world.com' }
  #   code = EmailVerificationCode.find_by_cleartext('hello@world.com')
  #   post verify_email_registrations_url(email: 'hello@world.com', email_verification_code: code.code)
  #
  #   post registrations_url, params: { email: 'hello@world.com' }
  #   assert_redirected_to create_password_registrations_url(email: 'hello@world.com',
  #                                                          email_verification_code: code.code)
  # end

  test 'a refused verification mail is recorded and reported without the address' do
    refusal = Net::SMTPServerBusy.new('421 4.7.0 Try again later, closing connection for <hello@hotmail.com>')
    notified = []
    EmailVerificationMailer.stub :with, ->(**) { raise refusal } do
      Airbrake.stub :notify, ->(*args) { notified << args } do
        # Ahoy skips requests it takes for bots, and a bare test request looks like one.
        post verify_human_registrations_url, params: { email: 'hello@hotmail.com' },
                                             headers: { 'User-Agent' => 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36' }
      end
    end

    assert_response :success
    assert_select '.bg-red-500', /Try again later/

    event = Ahoy::Event.where(name: 'registration_step').order(:id).last
    assert_equal({ 'step' => 'mail_failed', 'error' => 'SMTPServerBusy', 'smtp_code' => '421' },
                 event.properties.except('relying_party_id'))
    assert_equal 1, notified.size
    assert_equal 'Verification mail not sent: SMTPServerBusy 421', notified.first.first
    assert_no_match 'hello@', (event.properties.to_json + notified.inspect)
  end

  test 'status while the code is pending' do
    Authentication::RelyingParty.stub :fetch, nil do
      post verify_human_registrations_url, params: { email: 'hello@world.com' }
      get status_registrations_url(email: 'hello@world.com', client_id: 'oase.app')
      assert_response :no_content
    end
  end

  test 'status reports a bounce by sending the page back to itself' do
    Authentication::RelyingParty.stub :fetch, nil do
      post verify_human_registrations_url, params: { email: 'hello@world.com' }
      EmailVerificationCode.find_by_cleartext('hello@world.com').mark_bounced!('mailbox_not_found')

      get status_registrations_url(email: 'hello@world.com', client_id: 'oase.app')
      assert_response :success
      assert_equal verify_email_registrations_path(client_id: 'oase.app', email: 'hello@world.com'),
                   response.parsed_body['redirect_to']
    end
  end

  test 'status asks the bounce sources about the pending code' do
    Authentication::RelyingParty.stub :fetch, nil do
      post verify_human_registrations_url, params: { email: 'hello@world.com' }
      code = EmailVerificationCode.find_by_cleartext('hello@world.com')

      asked = nil
      Bounces.stub :detect!, ->(c, email:) { asked = [c, email]; c } do
        get status_registrations_url(email: 'hello@world.com', client_id: 'oase.app')
      end
      assert_response :no_content
      assert_equal [code, 'hello@world.com'], asked
    end
  end

  test 'verify_email explains a bounce and drops the code entry when the mail provably never landed' do
    Authentication::RelyingParty.stub :fetch, nil do
      post verify_human_registrations_url, params: { email: 'hello@world.com' }
      EmailVerificationCode.find_by_cleartext('hello@world.com').mark_bounced!('mailbox_not_found')

      # Ahoy skips requests it takes for bots, and a bare test request looks like one.
      get verify_email_registrations_url(email: 'hello@world.com', client_id: 'oase.app'),
          headers: { 'User-Agent' => 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36' }
      assert_response :success
      assert_select 'strong', text: 'hello@world.com'
      assert_select 'p', text: /does not exist/
      assert_select 'a.button.primary[href=?]', new_registration_path(client_id: 'oase.app', email: 'hello@world.com')
      assert_select 'input#email_verification_code', count: 0
      assert_no_match 'verifyEmailStatusPoller', response.body
      event = Ahoy::Event.order(:id).last
      assert_equal 'registration_step', event.name
      assert_equal({ 'step' => 'mail_bounced', 'reason' => 'mailbox_not_found' }, event.properties.slice('step', 'reason'))

      # A reload of the notice is not a second bounce.
      assert_no_difference -> { Ahoy::Event.count } do
        get verify_email_registrations_url(email: 'hello@world.com', client_id: 'oase.app'),
            headers: { 'User-Agent' => 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36' }
      end
    end
  end

  test 'verify_email keeps the code entry for a rejection that may have been a failed forward' do
    Authentication::RelyingParty.stub :fetch, nil do
      post verify_human_registrations_url, params: { email: 'hello@world.com' }
      EmailVerificationCode.find_by_cleartext('hello@world.com').mark_bounced!('rejected')

      get verify_email_registrations_url(email: 'hello@world.com', client_id: 'oase.app')
      assert_response :success
      assert_select 'p', text: /forwarding may be what failed/
      assert_select 'input#email_verification_code'
    end
  end

  test 'the verification mail is sent with a delivery token that matches the stored code' do
    post verify_human_registrations_url, params: { email: 'hello@world.com' }
    code = EmailVerificationCode.find_by_cleartext('hello@world.com')
    mail = ActionMailer::Base.deliveries.last

    assert code.delivery_token.present?
    assert_equal code.delivery_token, mail[Bounces::TOKEN_HEADER].to_s
  end

  test 'status once the flow finished elsewhere' do
    Authentication::RelyingParty.stub :fetch, nil do
      post verify_human_registrations_url, params: { email: 'hello@world.com' }
      Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
      EmailVerificationCode.find_by_cleartext('hello@world.com')&.destroy

      get status_registrations_url(email: 'hello@world.com', client_id: 'oase.app')
      assert_response :success
      assert_equal verify_password_path(celebrate: '0', client_id: 'oase.app', email: 'hello@world.com'),
                   response.parsed_body['redirect_to']
    end
  end

  test 'status once the code expired without an account' do
    Authentication::RelyingParty.stub :fetch, nil do
      get status_registrations_url(email: 'hello@world.com', client_id: 'oase.app')
      assert_response :success
      assert_equal login_path(client_id: 'oase.app', email: 'hello@world.com'),
                   response.parsed_body['redirect_to']
    end
  end

  test 'stale verify_email redirects to password once the account exists' do
    Authentication::RelyingParty.stub :fetch, nil do
      Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
      get verify_email_registrations_url(email: 'hello@world.com', client_id: 'oase.app')
      assert_redirected_to verify_password_url(client_id: 'oase.app', email: 'hello@world.com')
    end
  end

  test 'handle wrong email' do
    refuse = ->(*) { raise Net::SMTPFatalError, 'Hello' }
    EmailVerificationMailer.stub :with, refuse do
      post verify_human_registrations_url, params: { email: 'hello@gmail.dk' }
    end
    assert_response :success
  end

  test 'a refused verification mail leaves no code behind, so the next attempt sends again' do
    refuse = ->(*) { raise Net::SMTPSyntaxError, '501 5.1.3 Bad recipient address syntax' }
    EmailVerificationMailer.stub :with, refuse do
      post verify_human_registrations_url, params: { email: 'hello@world.com' }
    end
    assert_response :success
    assert_nil EmailVerificationCode.active_for_cleartext('hello@world.com')

    post registrations_url, params: { email: 'hello@world.com' }
    assert_redirected_to verify_human_registrations_url(email: 'hello@world.com')
  end

  test 'dots SMTP refuses get fixed as a hint that cannot be overruled' do
    { 'john.doe.@gmail.com' => 'john.doe@gmail.com', 'jo..hn@gmail.com' => 'jo.hn@gmail.com',
      '.john@gmail.com' => 'john@gmail.com' }.each do |typed, fixed|
      post registrations_url, params: { email: typed }
      assert_response :success, typed
      assert_select 'input#email[value=?]', fixed

      post registrations_url, params: { email: typed, email_validation_shown_for: typed }
      assert_response :success, typed
    end

    post registrations_url, params: { email: 'john.doe@gmail.com', email_validation_shown_for: 'john.doe.@gmail.com' }
    assert_redirected_to verify_human_registrations_url(email: 'john.doe@gmail.com')
  end

  test 'rejected turnstile token re-renders the human check with a message' do
    rejected = Struct.new(:body).new('{"success":false}')
    Faraday.stub :post, rejected do
      post verify_human_registrations_url, params: { email: 'hello@world.com', 'cf-turnstile-response': 'nope' }
    end
    assert_response :success
    assert_select '#turnstile_error:not(.hidden)', text: /not accepted/
    assert_empty ActionMailer::Base.deliveries
  end

  test 'the human check wires up the turnstile failure callbacks' do
    get verify_human_registrations_url(email: 'hello@world.com')
    assert_response :success
    assert_select '.cf-turnstile[data-error-callback="onTurnstileError"][data-unsupported-callback="onTurnstileUnsupported"]'
    assert_select '#turnstile_error.hidden'
  end

  test 'the flow from human verification' do
    # If no code given
    post verify_human_registrations_url, params: { email: 'hello@world.com' }
    assert_redirected_to verify_email_registrations_url(email: 'hello@world.com')

    email = ActionMailer::Base.deliveries.last
    assert email

    code = EmailVerificationCode.find_by_cleartext('hello@world.com')
    assert code
    assert_includes email.html_part.body.to_s, code.code

    # If I try to verify with the wrong code, it will send a new one
    post verify_email_registrations_url(email: 'hello@world.com', email_verification_code: 'wrong')
    assert_response :success

    new_email = ActionMailer::Base.deliveries.last
    new_code = EmailVerificationCode.find_by_cleartext('hello@world.com')
    assert_not_equal code.code, new_code.code
    assert_includes new_email.html_part.body.to_s, new_code.code

    # Now I will verify with the correct code
    post verify_email_registrations_url(email: 'hello@world.com', email_verification_code: new_code.code)
    assert_redirected_to create_password_registrations_url(email: 'hello@world.com',
                                                           email_verification_code: new_code.code)

    # If I provide almost blank password:
    post create_password_registrations_url(email: 'hello@world.com', email_verification_code: new_code.code,
                                           password: ' ', password_confirmation: ' ')
    assert_response :success

    # If they don't match
    post create_password_registrations_url(email: 'hello@world.com', email_verification_code: new_code.code,
                                           password: 'a', password_confirmation: 'b')
    assert_response :success

    # If I provide a good password and a client id
    Authentication::RelyingParty.stub :fetch, nil do
      post create_password_registrations_url(
        email: 'hello@world.com',
        email_verification_code: new_code.code,
        password: 'secret',
        password_confirmation: 'secret',
        client_id: 'oase.app',
        remember_me: 1
      )
      assert_redirected_to confirm_path(client_id: 'oase.app')

      # And we are logged in
      jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
      user_id = jar.encrypted[:user_id]
      vault_key = Base64.strict_decode64(jar.encrypted[:vault_key_base64])
      email = jar.encrypted[:email]

      assert_equal 'hello@world.com', email
      assert Authentication::Vault.personal_data(user_id, vault_key)

      # And we record that the email was verified
      hashed_email = Authentication::HashedEmail.find_by_cleartext('hello@world.com')
      assert hashed_email.email_verified_at
    end
  end

  test 'session login resets' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post authenticate_url,
         params: { email: 'hello@world.com', password: 'secret' }
    assert_redirected_to %r(\Ahttp://www.example.com/me)

    get login_url
    assert_response :success

    jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)
    user_id = jar.encrypted[:user_id]
    assert_nil user_id
  end

  test 'cookie login persists' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post authenticate_url,
         params: { email: 'hello@world.com', password: 'secret', remember_me: 1 }
    assert_redirected_to %r(\Ahttp://www.example.com/me)

    get login_url
    assert_response :redirect
  end

  test 'cookie login overruled with prompt=login' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post authenticate_url,
         params: { email: 'hello@world.com', password: 'secret', remember_me: 1 }
    assert_redirected_to %r(\Ahttp://www.example.com/me)

    url = login_url(prompt: 'login')
    get url
    assert_response :success
  end
end
