require 'test_helper'

class AhoyTrackedUrlsTest < ActionDispatch::IntegrationTest
  # A browser user agent: Ahoy skips what it takes for bots.
  BROWSER = { 'User-Agent' => 'Mozilla/5.0 (Macintosh) AppleWebKit/537.36 Chrome/130.0 Safari/537.36' }.freeze

  test 'a visit stores the landing page and referrer without secrets' do
    get '/login?email=someone%40example.com&email_verification_code=ab7k',
        headers: BROWSER.merge('Referer' => 'https://mail.example.com/inbox/1234?q=someone%40example.com')

    visit = Ahoy::Visit.order(:id).last
    assert_equal 'http://www.example.com/login', visit.landing_page
    assert_equal 'https://mail.example.com', visit.referrer
  end

  test 'a visit posted to the Ahoy API is scrubbed as well' do
    post '/ahoy/visits', params: { visit_token: SecureRandom.uuid, visitor_token: SecureRandom.uuid,
                                   landing_page: 'http://www.example.com/tokens/a352e8bb-56cb-4473-abf2-ede2f133d674/recoveries',
                                   referrer: 'http://www.example.com/registrations/magic?token=12.s3cr3t' },
                         headers: BROWSER, as: :json

    visit = Ahoy::Visit.order(:id).last
    assert_equal 'http://www.example.com/tokens/:secret/recoveries', visit.landing_page
    assert_equal 'http://www.example.com/registrations/magic', visit.referrer
  end
end
