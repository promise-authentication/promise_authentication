require 'test_helper'

# The login and registration password pages open with a short CSS show
# before the password form slides in. The field must be usable during
# that show: already in the markup, focusable, and focused right away, so
# typing can start before the form is in view. The focused field stays put
# in its final place while its screen slides in (password managers draw
# their icon and menu at the focused field), invisible only through the
# screen's opacity.
class PasswordFieldDuringShowTest < ActionDispatch::IntegrationTest
  FOCUS_NOW = "document.getElementById('password').focus({ preventScroll: true });".freeze

  def assert_password_field_ready_during_show
    assert_select '.screens.play .screen-password input#password[type=password]', 1
    field = css_select('input#password').first
    assert_nil field['disabled']
    assert_equal '1', field['tabindex']
    # Autofocus would scroll the still-offscreen field into view.
    assert_nil field['autofocus']
    field.ancestors.each do |node|
      next unless node.respond_to?(:[])

      assert_nil node['inert'], "#{node.name} makes the field inert"
      assert_nil node['hidden'], "#{node.name} hides the field"
      assert_nil node['aria-hidden'], "#{node.name} hides the field from assistive tech"
    end

    focus_script = css_select('script').find { |script| script.text.include?(FOCUS_NOW) }
    assert focus_script, 'expected the password field to be focused right away'
    assert focus_script['nonce'].present?
    assert_no_match(/animationend/, response.body)

    assert_select '.screen-password .password-field-wrapper.stay-put > input#password', 1
    assert_select '.stay-put', 1
    # The counter-slide must mirror the screen's slide exactly.
    assert_includes response.body, '.screens.play .screen-password { animation: screen-in .5s ease-out 2.35s both; }'
    assert_includes response.body, '.screens.play .stay-put { animation: stay-put .5s ease-out 2.35s backwards; }'
    assert_includes response.body, 'from { transform: translateX(110%); opacity: 0; }'
    assert_includes response.body, 'from { transform: translateX(-110cqw); pointer-events: none; }'
    assert_match(/\.screens\.play \{[^}]*container-type: inline-size;/, response.body)
  end

  def assert_plain_autofocus_without_show
    assert_select '.screens.play', 0
    assert_select 'input#password[autofocus]', 1
    assert_not_includes response.body, FOCUS_NOW
  end

  test 'signing in: the password field is focused while the welcome-back show plays' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!

    get verify_password_path(email: 'hello@world.com')

    assert_response :success
    assert_password_field_ready_during_show
  end

  test 'signing in again after a wrong password skips the show and autofocuses' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!
    post authenticate_url, params: { email: 'hello@world.com', password: 'wrong' }
    follow_redirect!

    assert_response :success
    assert_plain_autofocus_without_show
  end

  test 'registering: the new password field is focused while the e-mail-verified show plays' do
    get create_password_registrations_path(email: 'hello@world.com', email_verification_code: 'ab7k')

    assert_response :success
    assert_password_field_ready_during_show
    assert_select 'input#password_confirmation[type=password]', 1
  end

  test 'registering again after a password error skips the show and autofocuses' do
    post create_password_registrations_path(email: 'hello@world.com', email_verification_code: 'ab7k',
                                            password: 'a', password_confirmation: 'b')

    assert_response :success
    assert_plain_autofocus_without_show
  end
end
