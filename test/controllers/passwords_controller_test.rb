require 'test_helper'

class PasswordsControllerTest < ActionDispatch::IntegrationTest
  test 'changing password' do
    @email = 'hello@example.com'
    @old_password = 'old'
    Authentication::Services::Authenticate.new(email: @email, password: @old_password).register!
    post '/authenticate', params: { email: @email, password: @old_password, remember_me: 1 }
    assert cookies[:user_id]
    assert cookies[:vault_key_base64]

    post '/password', params: { current_password: @old_password, new_password: 'new' }

    jar = ActionDispatch::Cookies::CookieJar.build(request, cookies.to_hash)

    # Can still read personal data
    vault_key = Base64.strict_decode64(jar.encrypted[:vault_key_base64])
    user_id = jar.encrypted[:user_id]
    personal_data = Authentication::Vault.personal_data(user_id, vault_key)
    assert personal_data
  end

  test 'recovering password when mail not present' do
    assert_emails 1 do
      post '/password/recover', params: { email: 'not@there.com' }
      email = ActionMailer::Base.deliveries.first
      assert_includes email.html_part.body.to_s, 'not@there.com'
    end
    assert_redirected_to wait_password_path
  end

  test 'recovering password when mail present' do
    @email = 'hello@example.com'
    @old_password = 'old'
    auth = Authentication::Services::Authenticate.new(
      email: @email,
      password: @old_password
    )
    auth.register!

    assert_emails 1 do
      post '/password/recover', params: { email: @email }
      token = recovery_token_from_last_mail
      assert_equal Authentication::RecoveryToken.digest(token), Authentication::RecoveryToken.where(user_id: auth.user_id).last.token
      email = ActionMailer::Base.deliveries.first
      assert_includes email.to, @email
      assert_includes email.html_part.body.to_s, token
      assert_includes email.text_part.body.to_s, token
      assert_includes email.subject.to_s, 'Promise'
    end
    assert_redirected_to wait_password_path
  end

  test 'recovering password when mail present and there is a client id' do
    @email = 'hello@example.com'
    @old_password = 'old'
    auth = Authentication::Services::Authenticate.new(
      email: @email,
      password: @old_password
    )
    auth.register!

    relying_party_id = 'example.com'
    relying_party = Minitest::Mock.new
    relying_party.expect :knows_legacy_account?, false, []
    relying_party.expect :id, relying_party_id
    relying_party.expect :locale, nil
    relying_party.expect :name, 'Sandbox'
    # I'm not sure why this is needed: ~AL
    relying_party.expect :is_a?, false, [Hash]
    relying_party.expect :is_a?, false, [Array]

    Authentication::RelyingParty.stub :find, relying_party do
      assert_emails 1 do
        post '/password/recover', params: { email: @email, client_id: relying_party_id }
        token = recovery_token_from_last_mail
        assert_equal Authentication::RecoveryToken.digest(token), Authentication::RecoveryToken.where(user_id: auth.user_id).last.token
        email = ActionMailer::Base.deliveries.first
        assert_includes email.to, @email
        assert_includes email.subject.to_s, 'Sandbox'
        assert_includes email.subject.to_s, 'Promise'
        assert_includes email.html_part.body.to_s, token
        assert_includes email.text_part.body.to_s, token
        assert_includes email.html_part.body.to_s, 'Sandbox'
        assert_includes email.text_part.body.to_s, 'Sandbox'
      end
      assert_redirected_to wait_password_path(client_id: relying_party_id)
    end
  end

  def sign_in
    Authentication::Services::Authenticate.new(email: 'hello@example.com', password: 'old').register!
    post '/authenticate', params: { email: 'hello@example.com', password: 'old', remember_me: 1 }
  end

  test 'changing password with a missing field asks for both' do
    sign_in
    post '/password', params: { current_password: 'old', new_password: '' }

    assert_response :success
    assert_includes response.body, I18n.t('fill_both')
  end

  test 'changing password with a blank current password says what is wrong' do
    sign_in
    post '/password', params: { current_password: '', new_password: 'new' }

    assert_response :success
    assert_select 'p.input-label.font-bold', text: /Current password/
    assert_not_includes response.body, I18n.t('fill_both')
  end

  test 'changing password with the wrong current password says so' do
    sign_in
    post '/password', params: { current_password: 'wrong', new_password: 'new' }

    assert_response :success
    assert_includes response.body, I18n.t('password_not_matching')
  end

  test 'recovering password without an email asks for one' do
    post '/password/recover', params: { email: '' }

    assert_response :success
    assert_equal I18n.t('fill_email'), flash[:error]
    assert_no_emails
  end

  test 'recovering password with a rejected human check sends nothing' do
    rejected = Struct.new(:body).new('{"success":false}')
    Faraday.stub :post, rejected do
      post '/password/recover', params: { email: 'hello@example.com', 'cf-turnstile-response': 'nope' }
    end

    assert_response :success
    assert_equal I18n.t('fill_email'), flash[:error]
    assert_no_emails
  end

  test 'the login card fetches the party logo once, so a failed second fetch cannot break the page' do
    relying_party = Authentication::RelyingParty.new(id: 'example.com', name: 'Example')
    logos = ['data:image/png;base64,UE5H', nil]
    relying_party.define_singleton_method(:logo_data) { logos.shift }

    Authentication::RelyingParty.stub :find, relying_party do
      get new_password_path(client_id: 'example.com')
    end

    assert_response :success
    assert_select 'img[src="data:image/png;base64,UE5H"]'
  end
end
