require 'test_helper'

class FrenchLocaleTest < ActionDispatch::IntegrationTest
  %w[da fr].each do |locale|
    test "#{locale} translates every text, with the same interpolations as English" do
      assert_equal interpolations('en'), interpolations(locale)
    end
  end

  test 'French has every Rails default that English has' do
    assert_equal flatten(translations('rails.en', 'en')).keys.sort,
                 flatten(translations('rails.fr', 'fr')).keys.sort
  end

  test 'a French browser gets French pages' do
    get login_path, headers: { 'Accept-Language' => 'fr-FR,fr;q=0.9' }

    assert_response :success
    assert_select 'html[lang=fr]'
  end

  test 'the password field is labelled in French' do
    Authentication::Services::Authenticate.new(email: 'hello@world.com', password: 'secret').register!

    get verify_password_path(email: 'hello@world.com', locale: 'fr')

    assert_select 'label .input-label', text: 'Mot de passe'
  end

  test 'the footer offers French' do
    get login_path

    assert_select 'a[href*="locale=fr"]', text: 'Français'
  end

  test 'the verification mail is in French and links to the French page' do
    mail = in_french do
      EmailVerificationMailer.with(email: 'x@example.com', code: 'abcd', relying_party_name: 'Oase',
                                   magic_link_token: 'token').verify_email.message
    end

    assert_french mail, 'email_verification_mailer.verify_email.subject'
    # The link may open in a browser without the locale cookie.
    [mail.text_part, mail.html_part].each { |part| assert_match(%r{/magic\?\S*locale=fr}, part.decoded) }
  end

  test 'without a relying party the verification mail also fits a change of e-mail' do
    mail = in_french { EmailVerificationMailer.with(email: 'x@example.com', code: 'abcd').verify_email.message }

    assert_no_match(/créer votre compte/, mail.text_part.decoded)
  end

  test 'the recovery mail is in French and links to the French page' do
    mail = in_french do
      PasswordMailer.with(email: 'x@example.com', token: 'token').recover_password.message
    end

    assert_french mail, 'password_mailer.recover_password.subject'
    assert_includes mail.text_part.decoded, 'locale=fr'
  end

  private

  # The mail is lazy: .message renders it while the locale is still set.
  def in_french(&block)
    I18n.with_locale(:fr, &block)
  end

  def assert_french(mail, subject_key)
    assert_equal I18n.t(subject_key, locale: :fr), mail.subject
    assert_not_equal I18n.t(subject_key, locale: :en), mail.subject
    [mail.text_part, mail.html_part].each do |part|
      assert_no_match(/translation[ _]missing/i, part.decoded)
    end
  end

  def translations(file, locale)
    YAML.load_file(Rails.root.join('config', 'locales', "#{file}.yml")).fetch(locale)
  end

  def interpolations(locale)
    flatten(translations(locale, locale)).transform_values { |text| text.to_s.scan(/%\{\w+\}/).uniq.sort }
  end

  # { 'a' => { 'b' => 'text' } } becomes { 'a.b' => 'text' }
  def flatten(tree, prefix = nil)
    tree.each_with_object({}) do |(key, value), flat|
      path = [prefix, key].compact.join('.')
      value.is_a?(Hash) ? flat.merge!(flatten(value, path)) : flat[path] = value
    end
  end
end
