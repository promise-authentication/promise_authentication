require 'test_helper'

# The login and registration password pages open with a short CSS show,
# then the password form slides in and the password field takes focus.
# Focus waits for the slide-in's animationend, which never comes when the
# user prefers reduced motion (no animation runs), so that case focuses
# straight away.
class PasswordFocusAfterShowTest < ActionDispatch::IntegrationTest
  REDUCED_MOTION = "if (!matchMedia('(prefers-reduced-motion: no-preference)').matches) return focusPassword();".freeze

  def focus_script
    css_select('script').find { |script| script.text.include?('focusPassword') }
  end

  def assert_focus_follows_the_show
    assert_select '.screens.play .screen-password input#password[type=password]', 1
    assert_nil css_select('input#password').first['autofocus']

    script = focus_script
    assert script, 'expected a script that focuses the password field'
    assert script['nonce'].present?
    assert_includes script.text, "if (e.animationName === 'screen-in') focusPassword();"
    assert_includes script.text, REDUCED_MOTION
    assert_includes script.text, 'input.focus({ preventScroll: true })'
    # The reduced-motion path focuses at once, so the field must already
    # be parsed when the script runs.
    assert_operator response.body.index('id="password"'), :<, response.body.index(REDUCED_MOTION)
  end

  test 'signing in: focus follows the welcome-back show, or comes at once with reduced motion' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!

    get verify_password_path(email: 'hello@world.com')

    assert_response :success
    assert_focus_follows_the_show
  end

  test 'registering: focus follows the e-mail-verified show, or comes at once with reduced motion' do
    get create_password_registrations_path(email: 'hello@world.com', email_verification_code: 'ab7k')

    assert_response :success
    assert_focus_follows_the_show
  end

  test 'without the show (after a wrong password) the field autofocuses' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'wrong' }
    follow_redirect!

    assert_response :success
    assert_select '.screens.play', 0
    assert_select 'input#password[autofocus]', 1
  end

  test 'without the show (after a password error) the new password field autofocuses' do
    post create_password_registrations_path(email: 'hello@world.com', email_verification_code: 'ab7k',
                                            password: 'a', password_confirmation: 'b')

    assert_response :success
    assert_select '.screens.play', 0
    assert_select 'input#password[autofocus]', 1
  end
end
