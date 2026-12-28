require 'test_helper'

class StatisticsTest < ActiveSupport::TestCase
  test 'sweep_old! deletes visit statistics older than the retention period' do
    old_visit = Ahoy::Visit.create!(started_at: (Statistics::RETENTION + 1.day).ago)
    Ahoy::Event.create!(visit: old_visit, name: 'old', time: (Statistics::RETENTION + 1.day).ago)

    fresh_visit = Ahoy::Visit.create!(started_at: 1.day.ago)
    Ahoy::Event.create!(visit: fresh_visit, name: 'fresh', time: 1.day.ago)

    Statistics.sweep_old!

    assert_equal [fresh_visit.id], Ahoy::Visit.pluck(:id)
    assert_equal ['fresh'], Ahoy::Event.pluck(:name)
  end

  test 'sweep_old! keeps sign-in events — they feed the all-time per-service counts' do
    old_sign_in = Statistics::SignInEvent.create!(created_at: (Statistics::RETENTION + 1.day).ago)

    Statistics.sweep_old!

    assert_equal [old_sign_in.id], Statistics::SignInEvent.pluck(:id)
  end

  test 'stored visit URLs are scrubbed once, and clean ones are left alone' do
    leaky = Ahoy::Visit.create!(started_at: 1.day.ago,
                                landing_page: 'https://promiseauthentication.org/tokens/a352e8bb-56cb-4473-abf2-ede2f133d674/recoveries?locale=en',
                                referrer: 'https://promiseauthentication.org/registrations/magic?token=12.s3cr3t')
    external = Ahoy::Visit.create!(started_at: 1.day.ago, landing_page: 'https://promiseauthentication.org/login',
                                   referrer: 'https://mail.example.com/inbox?q=a%40b.dk')
    clean = Ahoy::Visit.create!(started_at: 1.day.ago, landing_page: 'https://promiseauthentication.org/login')
    garbled = Ahoy::Visit.create!(started_at: 1.day.ago, landing_page: 'not a url', referrer: 'https://oase.app/x?email=a')

    assert_equal 3, Statistics.scrub_visit_urls!
    assert_equal 0, Statistics.scrub_visit_urls!

    assert_equal ['https://promiseauthentication.org/tokens/:secret/recoveries', 'https://promiseauthentication.org/registrations/magic'],
                 leaky.reload.slice(:landing_page, :referrer).values
    assert_equal 'https://mail.example.com', external.reload.referrer
    assert_equal 'https://promiseauthentication.org/login', clean.reload.landing_page
    assert_equal [nil, 'https://oase.app'], garbled.reload.slice(:landing_page, :referrer).values
  end
end
