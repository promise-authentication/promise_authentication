require 'test_helper'

class TrackedUrlTest < ActiveSupport::TestCase
  HOST = 'promiseauthentication.org'

  def scrub(url, own_host: HOST)
    TrackedUrl.scrub(url, own_host: own_host)
  end

  test 'a recovery link keeps its shape but not its token' do
    assert_equal 'https://promiseauthentication.org/tokens/:secret/recoveries',
                 scrub('https://promiseauthentication.org/tokens/a352e8bb-56cb-4473-abf2-ede2f133d674/recoveries?locale=en')
  end

  test 'a short token after /tokens/ is masked too' do
    assert_equal 'https://promiseauthentication.org/tokens/:secret', scrub('https://promiseauthentication.org/tokens/abc')
  end

  test 'magic links, e-mail addresses and codes in the query are dropped' do
    assert_equal 'https://promiseauthentication.org/registrations/magic',
                 scrub('https://promiseauthentication.org/registrations/magic?token=12.s3cr3t')
    assert_equal 'https://promiseauthentication.org/registrations/create_password',
                 scrub('https://promiseauthentication.org/registrations/create_password?email=a%40b.dk&email_verification_code=ab7k#top')
  end

  test 'readable paths are kept, opaque ids anywhere are masked' do
    assert_equal 'https://promiseauthentication.org/a/oase.app', scrub('https://promiseauthentication.org/a/oase.app')
    assert_equal 'https://promiseauthentication.org/x/:secret/y',
                 scrub('https://promiseauthentication.org/x/0f1e2d3c4b5a69788796a5b4c3d2e1f0/y')
    assert_equal 'https://promiseauthentication.org/', scrub('https://promiseauthentication.org/')
  end

  test 'a path segment with an e-mail address is masked, encoded or not' do
    assert_equal 'https://promiseauthentication.org/admin/relying_parties/:secret',
                 scrub('https://promiseauthentication.org/admin/relying_parties/someone.else@example.com')
    assert_equal 'https://promiseauthentication.org/a/:secret', scrub('https://promiseauthentication.org/a/someone%40example.com')
    assert_equal 'https://promiseauthentication.org/a/:secret', scrub('https://promiseauthentication.org/a/someone%40EXAMPLE.com')
  end

  test 'credentials in the URL are dropped and a non-default port is kept' do
    assert_equal 'http://localhost:3003/login', scrub('http://user:pass@localhost:3003/login', own_host: 'localhost')
  end

  test 'another site keeps only its origin' do
    assert_equal 'https://mail.example.com', scrub('https://mail.example.com/inbox/message/1234?q=a%40b.dk')
    assert_equal 'https://oase.app', scrub('https://oase.app/authenticate?email=a%40b.dk', own_host: nil)
  end

  test 'blank, non-web and unparsable URLs are not kept' do
    assert_nil scrub(nil)
    assert_nil scrub('')
    assert_nil scrub('mailto:a@b.dk')
    assert_nil scrub('oase://authenticate?id_token=x')
    assert_nil scrub('https://exa mple.com/')
  end
end
