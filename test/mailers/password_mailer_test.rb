require 'test_helper'

class PasswordMailerTest < ActionMailer::TestCase
  test 'links in mails point at the configured public host' do
    assert_equal 'promiseauthentication.org', Rails.configuration.x.promise_host
    assert_equal({ host: 'promiseauthentication.org', protocol: 'https' },
                 ActionMailer::Base.default_url_options.slice(:host, :protocol))
  end
end
